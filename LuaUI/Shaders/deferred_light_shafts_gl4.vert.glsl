#version 420
#extension GL_ARB_uniform_buffer_object : require
#extension GL_ARB_shader_storage_buffer_object : require
#extension GL_ARB_shading_language_420pack : require

// Volumetric light shaft vertex shader for Deferred Lights GL4 (lightType = 'shaft').
// Shares the exact instance VBO layout and unit-sphere mesh with point lights.

layout (location = 0) in vec4 position;
layout (location = 3) in vec4 worldposrad;  // xyz: center/piece offset, w: shaft world radius
layout (location = 4) in vec4 worldposrad2; // x: coreRadius, y: occlBias, z: pulseFreq, w: unused
layout (location = 5) in vec4 lightcolor;   // rgb: shaft color, a: base intensity
layout (location = 6) in vec4 modelfactor_specular_scattering_lensflare;
layout (location = 7) in vec4 otherparams;  // spawnframe, lifetime, sustain, selfshadowing
layout (location = 8) in vec4 color2;
layout (location = 9) in uint pieceIndex;
layout (location = 10) in uvec4 instData;

//__ENGINEUNIFORMBUFFERDEFS__
//__DEFINES__

#if USEQUATERNIONS == 0
	layout(std140, binding = 0) readonly buffer MatrixBuffer {
		mat4 mat[];
	};
#else
	//__QUATERNIONDEFS__
#endif

struct SUniformsBuffer {
	uint composite; // u8 drawFlag; u8 unused1; u16 id;
	uint unused2;
	uint unused3;
	uint unused4;
	float maxHealth;
	float health;
	float unused5;
	float unused6;
	vec4 drawPos;
	vec4 speed;
	vec4[4] userDefined;
};

layout(std140, binding = 1) readonly buffer UniformsBuffer {
	SUniformsBuffer uni[];
};

#define UNITID (uni[instData.y].composite >> 16)
#define SNORM2NORM(value) ((value) * 0.5 + 0.5)

uniform float attachedtounitID = 0.0;
uniform float radiusMultiplier = 1.0;

out DataVS {
	flat vec4 v_centerHalfUV; // xy: centerUV, zw: halfSizeUV
	flat vec4 v_shaftColor;   // rgb: color, a: final intensity (pulse * zoomFade * lifetime)
	flat vec4 v_shaftParams;  // x: coreViewZ, y: coreScreenR, z: occlBias, w: unused
};

void main()
{
	float time = timeInfo.x + timeInfo.w;
	float lightRadius = worldposrad.w * radiusMultiplier;
	vec4 col = lightcolor;

	mat4 placeInWorldMatrix = mat4(1.0);
	bool unitHidden = false;
	float phaseSeed = 0.0;

	if (attachedtounitID > 0.5) {
		#if USEQUATERNIONS == 0
			placeInWorldMatrix = mat[instData.x];
			if (pieceIndex > 0u) {
				placeInWorldMatrix = placeInWorldMatrix * mat[instData.x + pieceIndex];
			}
		#else
			Transform tx = GetModelWorldTransform(instData.x);
			if (pieceIndex > 0u) {
				Transform ty = GetPieceModelTransform(instData.x, pieceIndex - 1);
				tx = ApplyTransform(tx, ty);
			}
			placeInWorldMatrix = TransformToMatrix(tx);
		#endif

		if ((uni[instData.y].composite & 0x00001fu) == 0u) {
			unitHidden = true;
		}
		uint teamIndex = (instData.z & 0x000000FFu);
		if (any(lessThan(col.rgb, vec3(-0.01)))) {
			col.rgb = teamColor[teamIndex].rgb;
		}
		phaseSeed = float(UNITID);
	}

	float elapsedframes = time - otherparams.x;
	float lifetime = otherparams.y;
	float sustain = otherparams.z;
	if (lifetime > 0.0) {
		if (sustain > 1.0) {
			col.a = clamp(col.a * (lifetime - elapsedframes) / max(lifetime - sustain, 0.001), 0.0, col.a);
		} else {
			col.a = clamp(col.a * exp(-sustain * elapsedframes * 100.0), 0.0, col.a);
		}
	}

	vec3 localCenter = worldposrad.xyz;
	vec3 worldCenter = (placeInWorldMatrix * vec4(localCenter, 1.0)).xyz;
	// Inverted sphere (1.25x covers full disk even on coarse 8x4 sphere mesh, safe when camera is inside)
	vec3 worldVert   = (placeInWorldMatrix * vec4(localCenter - position.xyz * lightRadius * 1.25, 1.0)).xyz;

	vec4 centerView = cameraView * vec4(worldCenter, 1.0);
	float coreViewZ = -centerView.z;
	float zoomFade  = 1.0 - clamp((coreViewZ - 1900.0) / 1400.0, 0.0, 1.0);

	float coreR     = (worldposrad2.x > 0.0) ? worldposrad2.x : (lightRadius * 0.15);
	float occlBias  = (worldposrad2.y > 0.0) ? worldposrad2.y : 16.0;
	float pulseFreq = worldposrad2.z;
	float pulse     = (pulseFreq > 0.0) ? (0.90 + 0.10 * sin(timeInfo.y * pulseFreq + phaseSeed)) : 1.0;

	if (unitHidden || coreViewZ <= 20.0 || zoomFade <= 0.01 || col.a <= 0.001 || lightRadius <= 0.001) {
		gl_Position = vec4(2.0, 2.0, 2.0, 1.0);
		v_centerHalfUV = vec4(0.0);
		v_shaftColor = vec4(0.0);
		v_shaftParams = vec4(0.0);
		return;
	}

	vec4 centerClip = cameraProj * centerView;
	vec2 centerUV = SNORM2NORM(centerClip.xy / centerClip.w);
	float aspect = viewGeometry.x / max(viewGeometry.y, 1.0);
	float halfH = min((lightRadius * cameraProj[1][1]) / (2.0 * coreViewZ), 0.55);
	float halfW = min(halfH / aspect, 0.55);

	v_centerHalfUV = vec4(centerUV, halfW, halfH);
	v_shaftColor   = vec4(col.rgb, col.a * pulse * zoomFade);
	v_shaftParams  = vec4(coreViewZ, clamp(coreR / lightRadius, 0.08, 0.45), occlBias, 0.0);
	gl_Position    = cameraViewProj * vec4(worldVert, 1.0);
}
