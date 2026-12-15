#version 430
#extension GL_ARB_uniform_buffer_object : require
#extension GL_ARB_shading_language_420pack: require
#extension GL_ARB_shader_storage_buffer_object : require

// Instanced vertex shader for overdrive cables. Reads geometry pre-baked by
// gfx_overdrive_cables.comp.glsl (binding=7) and per-edge metadata (binding=4)
// and emits the exact DataGS interface expected by gfx_overdrive_cables.frag.glsl.

const int MAX_SEGMENTS   = __MAX_CABLE_SEGMENTS__;
const int VERTS_PER_EDGE = (MAX_SEGMENTS + 1) * 3 + 9;

const float MIN_TRUNK_WIDTH  = 2.2;
const float MAX_TRUNK_WIDTH  = 4.2;
const float MAX_CAPACITY_REF = 200.0;
const float BRANCH_WIDTH     = 2.1;

layout (location = 0) in vec2 vInfo; // (uvY, isBranch)

struct CableEdge {
	vec4 endpoints;  // (ax, az, bx, bz)
	vec4 cableData;  // (capacity, appearTime, witherTime, slotFloat)
	vec4 gridData;   // (eff, flow, isOwnAlly / ghost flag, 0.0)
};

struct BakedVertex {
	vec4 posAlong;   // xyz = worldPos, w = cableUV.x (along), or < -1e8 if culled
	vec4 tanSpawn;   // xyz = cableTangent, w = spawnAlongMain
};

layout (std430, binding = 4) readonly buffer cableEdgesBuffer {
	CableEdge cableEdges[];
};

layout (std430, binding = 7) readonly buffer cableBakedVertsBuffer {
	BakedVertex bakedVerts[];
};

//__ENGINEUNIFORMBUFFERDEFS__

// Block name and layout match `in DataGS` in gfx_overdrive_cables.frag.glsl exactly.
out DataGS {
	vec3 worldPos;
	float capacity;
	float isBranch;
	float width;
	vec2 cableUV;
	vec2 timeData;
	vec3 gridData;
	vec3 cableTangent;
	float spawnAlongMain;
	flat int gsSlot;
};

void main() {
	uint edgeIdx = uint(gl_InstanceID);
	uint vIdx    = edgeIdx * uint(VERTS_PER_EDGE) + uint(gl_VertexID);

	CableEdge   edge = cableEdges[edgeIdx];
	BakedVertex bv   = bakedVerts[vIdx];

	if (bv.posAlong.w < -1e8) {
		gl_Position    = vec4(2.0, 2.0, 2.0, 1.0);
		worldPos       = vec3(0.0);
		capacity       = 0.0;
		isBranch       = 0.0;
		width          = 0.0;
		cableUV        = vec2(0.0);
		timeData       = vec2(0.0);
		gridData       = vec3(0.0);
		cableTangent   = vec3(1.0, 0.0, 0.0);
		spawnAlongMain = 0.0;
		gsSlot         = -1;
		return;
	}

	vec3 wp   = bv.posAlong.xyz;
	float cap = edge.cableData.x;
	float widthVal = MIN_TRUNK_WIDTH +
		clamp(cap / MAX_CAPACITY_REF, 0.0, 1.0) * (MAX_TRUNK_WIDTH - MIN_TRUNK_WIDTH);

	worldPos       = wp;
	capacity       = cap;
	isBranch       = vInfo.y;
	width          = (vInfo.y > 0.5) ? max(2.5, widthVal * BRANCH_WIDTH) : widthVal;
	cableUV        = vec2(bv.posAlong.w, vInfo.x);
	timeData       = edge.cableData.yz;
	gridData       = edge.gridData.xyz;
	cableTangent   = bv.tanSpawn.xyz;
	spawnAlongMain = bv.tanSpawn.w;
	gsSlot         = int(edge.cableData.w);

#ifdef SHADOW_PASS
	// Recoil shadow-map convention (mirrors cus_gl4.vert.glsl's shadow pass):
	// shadowView maps to a recentred space that needs +0.5 on XY before shadowProj.
	vec4 lightVertexPos = shadowView * vec4(wp, 1.0);
	lightVertexPos.xy += vec2(0.5);
	lightVertexPos.z += 5e-5;
	gl_Position = shadowProj * lightVertexPos;
#else
	gl_Position = cameraViewProj * vec4(wp, 1.0);
#endif
}
