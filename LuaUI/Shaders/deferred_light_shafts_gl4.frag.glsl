#version 420
#extension GL_ARB_uniform_buffer_object : require
#extension GL_ARB_shading_language_420pack : require

// Volumetric light shaft fragment shader for Deferred Lights GL4 (lightType = 'shaft').
// Performs 3D-depth-occluded radial shadow-ray marching with soft finite-core penumbras.

//__ENGINEUNIFORMBUFFERDEFS__
//__DEFINES__

#ifndef DEPTH_CLIP01
#define DEPTH_CLIP01 1
#endif

uniform sampler2D mapDepths;
uniform sampler2D modelDepths;

uniform float intensityMultiplier = 1.0;
uniform float shaftIntensity = 1.0;

in DataVS {
	flat vec4 v_centerHalfUV; // xy: centerUV, zw: halfSizeUV
	flat vec4 v_shaftColor;   // rgb: color, a: final intensity
	flat vec4 v_shaftParams;  // x: coreViewZ, y: coreScreenR, z: occlBias, w: unused
};

out vec4 fragColor;

float IGN(vec2 p) {
	return fract(52.9829189 * fract(dot(p, vec2(0.06711056, 0.00583715))));
}

float SampleLinearDist(vec2 uv) {
	float md = textureLod(mapDepths, uv, 0.0).r;
	float ud = textureLod(modelDepths, uv, 0.0).r;
	float d  = min(md, ud);
	if (d >= 0.99995) {
		return 1e6;
	}
#if (DEPTH_CLIP01 == 1)
	float clipZ = d;
#else
	float clipZ = d * 2.0 - 1.0;
#endif
	vec4 vp = cameraProjInv * vec4(uv * 2.0 - 1.0, clipZ, 1.0);
	return -(vp.z / vp.w);
}

void main()
{
	vec2 screenUV = (gl_FragCoord.xy - viewGeometry.zw) / viewGeometry.xy;
	if (any(lessThan(screenUV, vec2(0.001))) || any(greaterThan(screenUV, vec2(0.999)))) {
		discard;
	}

	vec2 centerUV   = v_centerHalfUV.xy;
	vec2 halfSizeUV = max(v_centerHalfUV.zw, vec2(1e-5));
	vec2 vLocal     = (screenUV - centerUV) / halfSizeUV;
	float rLocal    = length(vLocal);
	if (rLocal >= 1.0 || v_shaftColor.a <= 0.001) {
		discard;
	}

	float coreViewZ   = v_shaftParams.x;
	float coreScreenR = v_shaftParams.y;
	float occlBias    = v_shaftParams.z;
	float uTime       = timeInfo.y;

	float edgeFade = pow(1.0 - smoothstep(0.08, 1.0, rLocal), 1.90);

	float angle = atan(vLocal.y, vLocal.x);
	float rayModRaw = 0.84
		+ 0.10 * sin(angle * 7.0 + uTime * 0.55)
		+ 0.07 * sin(angle * 13.0 - uTime * 0.95)
		+ 0.05 * cos(angle * 19.0 + uTime * 0.35);
	float rayMod = mix(1.0, rayModRaw, smoothstep(0.10, 0.42, rLocal));

	const int SAMPLES = 32;
	float jitter = IGN(gl_FragCoord.xy);
	vec2 rayVec = centerUV - screenUV;
	float rayLen = max(rLocal, 1e-4);
	vec2 perpLocal = vec2(-vLocal.y, vLocal.x) / rayLen;
	vec2 perpUV = perpLocal * halfSizeUV;

	float trans    = 1.0;
	float shaftSum = 0.0;
	float wSum     = 0.0;

	for (int i = 0; i < SAMPLES; ++i) {
		float t = 1.0 - (float(i) + jitter) / float(SAMPLES);
		float lateral = (fract(jitter + float(i) * 0.61803398875) - 0.5) * 2.0;
		float coneWidth = coreScreenR * (0.28 + 0.55 * (1.0 - t));
		vec2 sUV = screenUV + rayVec * t + perpUV * (lateral * coneWidth);

		if (any(lessThan(sUV, vec2(0.002))) || any(greaterThan(sUV, vec2(0.998)))) {
			break;
		}

		float sDist = SampleLinearDist(sUV);
		float occ = 1.0 - smoothstep(coreViewZ - occlBias - 24.0, coreViewZ - occlBias + 10.0, sDist);

		float distToCore = rLocal * (1.0 - t);
		float selfClear = smoothstep(coreScreenR * 0.35, coreScreenR * 0.95, distToCore);
		trans *= (1.0 - occ * selfClear * 0.24);

		float w = 1.0 - 0.55 * t;
		shaftSum += trans * w;
		wSum += w;
	}

	float rayVis = shaftSum / max(wSum, 1e-4);
	float coreGlow = exp(-rLocal * rLocal * 10.0) * 0.42;
	float beam = (rayVis * edgeFade * rayMod * 0.80 + coreGlow * rayVis) * v_shaftColor.a * shaftIntensity * intensityMultiplier;
	vec3 col = mix(v_shaftColor.rgb, vec3(1.0, 0.98, 0.95), clamp(coreGlow * 0.85, 0.0, 0.65));

	// Soft-screen blended via (GL_ONE, GL_ONE_MINUS_SRC_COLOR)
	fragColor = vec4(clamp(col * beam, 0.0, 0.88), 1.0);
}
