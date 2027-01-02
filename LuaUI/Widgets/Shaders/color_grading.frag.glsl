#version 420 core

// Zero-K Color Grading Fragment Shader
// Single-pass tone and color grading running in DrawWorld() after terrain,
// units, and deferred lights, and BEFORE healthbars, tactical overlays,
// bloom, CAS sharpen, and Chili UI.
//
// Designed for RTS readability:
//   - Separate Terrain vs. Units & Features parameters using the map/model depth buffers.
//   - Asymmetric luminance curve: deepens washed-out shadows without blowing out
//     bright white armor or clipping saturated team colors.
//   - Dark-crush floor: keeps dark units and dark maps legible.
//   - Subtle cool-shadow / warm-sun balance: counters muddy ambient haze.
//   - Smart vibrance + gentle highlight rolloff: richer terrain, sculpted armor.
//   - Emissive protection: glowing cores, visors, and lamps stay bright.
//
// Licensed under GNU GPL, v2 or later.

in vec2 v_uv;
out vec4 fragColor;

uniform sampler2D sceneTex;       // unit 0: copied world framebuffer
uniform sampler2D modelEmitTex;   // unit 1: $model_gbuffer_emittex
uniform sampler2D modelDepthTex;  // unit 2: $model_gbuffer_zvaltex
uniform sampler2D mapDepthTex;    // unit 3: $map_gbuffer_zvaltex

// Terrain grading:
// x = shadowContrast (1.0..1.6), y = highlightGain (0.9..1.2),
// z = shadowDepth (0.0..1.0),    w = splitTone (0.0..1.2)
uniform vec4 uTerrainGradeParams;

// x = vibrance (-0.2..0.36),     y = shoulderStrength (0.0..1.0),
// z = darkFloor (0.20..0.80),    w = reserved
uniform vec4 uTerrainToneParams;

// Units & Features grading:
// x = shadowContrast (1.0..1.6), y = highlightGain (0.9..1.2),
// z = shadowDepth (0.0..1.0),    w = splitTone (0.0..1.2)
uniform vec4 uModelGradeParams;

// x = vibrance (-0.2..0.36),     y = shoulderStrength (0.0..1.0),
// z = emitBoost (0.0..0.6),      w = highlightDesat (0.0..0.4)
uniform vec4 uModelToneParams;

// x = darkFloor (0.20..0.80),    y/z/w = reserved
uniform vec4 uModelExtraParams;

float Luma(vec3 c) {
	return dot(c, vec3(0.2126, 0.7152, 0.0722));
}

// Smooth asymmetric luminance curve around linear pivot P = 0.28 (~56% sRGB).
// Deepens lifted shadows cleanly while keeping midtones and highlights controlled.
float AsymmetricToneLuma(float lum, float shadowContrast, float highlightGain, float shadowDepth, float darkFloor) {
	const float P = 0.28;

	// Shadow branch (lum <= P): power toe with smooth dark-floor protection
	float tLow = clamp(lum / P, 0.0, 1.0);
	float lowCurve = P * pow(tLow, shadowContrast);

	// Gentle shadow anchor in the lifted 0.03..0.22 band, fading out near pure black
	float midShadowBand = smoothstep(0.008, 0.045, lum) * (1.0 - smoothstep(0.09, 0.26, lum));
	lowCurve *= (1.0 - 0.16 * shadowDepth * midShadowBand);

	// Highlight branch (lum > P): gentle linear gain (avoids highlight blowout)
	float highCurve = P + (lum - P) * highlightGain;

	// C1-smooth transition across the pivot band
	float blend = smoothstep(P * 0.72, P * 1.28, lum);
	float mapped = mix(lowCurve, highCurve, blend);

	// Smooth dark-crush floor so dark maps and dark unit armor remain legible
	return max(mapped, lum * darkFloor);
}

// Soft highlight shoulder: prevents sunlit armor and bright team colors from
// hard-clipping flatly to 1.0 while keeping emissive cores richly saturated.
vec3 SoftHighlightShoulder(vec3 lin, float shoulderStrength, float highlightDesat, float emitMask) {
	float peak = max(lin.r, max(lin.g, lin.b));
	if (peak <= 0.62 || shoulderStrength <= 0.001) {
		return max(lin, vec3(0.0));
	}
	float excess = peak - 0.62;
	float compressedPeak = 0.62 + (0.38 * excess) / (0.38 + excess * (0.65 + 0.55 * shoulderStrength));
	vec3 res = lin * (compressedPeak / peak);

	// Gentle peak desaturation on bright sunlit armor so curved bevels show shading;
	// never desaturate glowing emissive parts.
	float desat = smoothstep(0.60, 1.50, peak) * highlightDesat * (1.0 - emitMask);
	float resLum = Luma(res);
	res = mix(res, vec3(resLum), desat);
	return res;
}

void main() {
	vec3 sceneSrgb = textureLod(sceneTex, v_uv, 0.0).rgb;

	float mapDepth   = textureLod(mapDepthTex, v_uv, 0.0).r;
	float modelDepth = textureLod(modelDepthTex, v_uv, 0.0).r;
	bool hasModel    = (modelDepth > 0.0 && modelDepth < 1.0);
	bool hasMap      = (mapDepth > 0.0 && mapDepth < 0.9999);
	bool isModel     = hasModel && (!hasMap || modelDepth < mapDepth);
	bool isTerrain   = hasMap && !isModel;

	// Leave pure skybox pixels untouched
	if (!isTerrain && !isModel) {
		fragColor = vec4(sceneSrgb, 1.0);
		return;
	}

	vec3 lin = pow(max(sceneSrgb, vec3(0.0)), vec3(2.2));

	// Detect unit emissive parts (mex core, visors, lamps, energy rings)
	float emitMask = 0.0;
	if (isModel) {
		vec3 emitSrgb = textureLod(modelEmitTex, v_uv, 0.0).rgb;
		float emPeak  = max(emitSrgb.r, max(emitSrgb.g, emitSrgb.b));
		if (emPeak > 0.06) {
			emitMask = smoothstep(0.08, 0.42, emPeak);
			float emitBoost = uModelToneParams.z;
			if (emitBoost > 0.001) {
				// Higher exponent keeps amber/plasma hues saturated instead of bleaching white
				vec3 richEmit = pow(max(emitSrgb, vec3(0.0)), vec3(2.5));
				lin += richEmit * (emitMask * emitBoost);
			}
		}
	}

	vec4 gradeParams       = isTerrain ? uTerrainGradeParams : uModelGradeParams;
	float shadowContrast   = gradeParams.x;
	float highlightGain    = gradeParams.y;
	float shadowDepth      = gradeParams.z;
	float splitTone        = gradeParams.w;

	float vibrance         = isTerrain ? uTerrainToneParams.x : uModelToneParams.x;
	float shoulderStrength = isTerrain ? uTerrainToneParams.y : uModelToneParams.y;
	float darkFloor        = isTerrain ? uTerrainToneParams.z : uModelExtraParams.x;
	float highlightDesat   = isTerrain ? 0.0                  : uModelToneParams.w;

	// 1. Asymmetric luminance mapping (deepens washed-out shadows, protects highlights)
	float lum = max(Luma(lin), 1e-5);
	float targetLum = AsymmetricToneLuma(lum, shadowContrast, highlightGain, shadowDepth, darkFloor);
	float scale = mix(targetLum / lum, 1.0, emitMask * 0.70);
	lin *= scale;

	// 2. Subtle cool-shadow / warm-sun balance (counters muddy yellow-olive ambient fill)
	if (splitTone > 0.001) {
		float newLum = Luma(lin);
		float shW = (1.0 - smoothstep(0.01, 0.22, newLum)) * splitTone;
		float hiW = smoothstep(0.24, 0.76, newLum) * splitTone;
		vec3 tint = mix(vec3(1.0), vec3(0.93, 0.98, 1.07), shW)
		          * mix(vec3(1.0), vec3(1.035, 1.008, 0.955), hiW);
		lin *= mix(tint, vec3(1.0), emitMask);
	}

	// 3. Smart vibrance: enriches muted surfaces without oversaturating bright team colors
	if (abs(vibrance) > 0.001) {
		float maxC = max(lin.r, max(lin.g, lin.b));
		float minC = min(lin.r, min(lin.g, lin.b));
		float sat  = (maxC > 1e-4) ? ((maxC - minC) / maxC) : 0.0;
		float vibAmt = vibrance * (1.0 - sat * sat);
		float gLum = Luma(lin);
		lin = max(mix(vec3(gLum), lin, 1.0 + vibAmt), vec3(0.0));
	}

	// 4. Soft highlight shoulder + bevel shading rolloff
	lin = SoftHighlightShoulder(lin, shoulderStrength, highlightDesat, emitMask);

	vec3 outSrgb = pow(clamp(lin, 0.0, 1.0), vec3(1.0 / 2.2));
	fragColor = vec4(outSrgb, 1.0);
}
