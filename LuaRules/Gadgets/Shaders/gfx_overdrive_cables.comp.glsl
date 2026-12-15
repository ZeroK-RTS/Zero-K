#version 430
#extension GL_ARB_uniform_buffer_object : require
#extension GL_ARB_shading_language_420pack: require
#extension GL_ARB_shader_storage_buffer_object : require

// Compute bake pass for overdrive cables (replaces gfx_overdrive_cables.geom.glsl).
// One invocation per cable edge: computes the adaptive terrain-following centerline,
// both raised tent slopes (sharing the ridge apex -> 23 * 3 = 69 vertices), and up
// to 3 lateral twigs (3 * 3 = 9 vertices) into a baked vertex SSBO reused by the
// forward, shadow, and deferred vertex shaders. Also updates the per-edge LOS
// coverage bitmask SSBO once per edge when ghosts are enabled.

layout (local_size_x = 64, local_size_y = 1, local_size_z = 1) in;

const int MAX_SEGMENTS   = __MAX_CABLE_SEGMENTS__;
const int TENT_STATIONS  = MAX_SEGMENTS + 1;
const int TENT_VERTS     = TENT_STATIONS * 3; // per station: outerL, apex, outerR
const int TWIG_SLOTS     = 3;
const int VERTS_PER_EDGE = TENT_VERTS + TWIG_SLOTS * 3;

const float CULLED_ALONG = -1e9;

layout (binding = 1) uniform sampler2D heightmapTex;
layout (binding = 0) uniform sampler2D infoTex;       // $info:los; same texture FS samples
uniform int numEdges;
uniform float ghostsEnabled;     // 1.0 = run coverage SSBO updates, 0.0 = bypass

struct CableEdge {
	vec4 endpoints;  // (ax, az, bx, bz)
	vec4 cableData;  // (capacity, appearTime, witherTime, slotFloat)
	vec4 gridData;   // (eff, flow, isOwnAlly / ghost flag, 0.0)
};

struct BakedVertex {
	vec4 posAlong;   // xyz = worldPos, w = cableUV.x (along), or CULLED_ALONG if unused
	vec4 tanSpawn;   // xyz = cableTangent, w = spawnAlongMain (lenPerSeg for tent, rootAlong for twig)
};

layout (std430, binding = 4) readonly buffer cableEdgesBuffer {
	CableEdge cableEdges[];
};

layout (std430, binding = 6) coherent buffer cableCoverageBuffer {
	uvec4 cableCoverage[];
};

layout (std430, binding = 7) writeonly buffer cableBakedVertsBuffer {
	BakedVertex bakedVerts[];
};

//__ENGINEUNIFORMBUFFERDEFS__

float heightAtWorldPos(vec2 w) {
	vec2 inverseMapSize = 1.0 / mapSize.xy;
	const vec2 heightmaptexel = vec2(8.0, 8.0);
	w += vec2(-8.0, -8.0) * (w * inverseMapSize) + vec2(4.0, 4.0);
	vec2 uvhm = clamp(w, heightmaptexel, mapSize.xy - heightmaptexel);
	uvhm = uvhm * inverseMapSize;
	return textureLod(heightmapTex, uvhm, 0.0).x;
}

vec3 terrainNormal(vec2 xz) {
	const float E = 8.0;
	float hxR = heightAtWorldPos(xz + vec2( E, 0.0));
	float hxL = heightAtWorldPos(xz + vec2(-E, 0.0));
	float hzU = heightAtWorldPos(xz + vec2(0.0,  E));
	float hzD = heightAtWorldPos(xz + vec2(0.0, -E));
	return normalize(vec3(hxL - hxR, 2.0 * E, hzD - hzU));
}

float gsHash(float x, float z, float seed) {
	return fract(sin(x * 12.9898 + z * 78.233 + seed * 43.17) * 43758.5453) * 2.0 - 1.0;
}
float gsHashU(float x, float z, float seed) {
	return (gsHash(x, z, seed) + 1.0) * 0.5;
}
float gsNoiseScale(float t) {
	if (t < 0.1) return t / 0.1;
	if (t > 0.9) return (1.0 - t) / 0.1;
	return 1.0;
}

const float NOISE_CELL = 16.0;
float gsValueNoise2(vec2 w, float seed) {
	vec2 q  = w * (1.0 / NOISE_CELL);
	vec2 i0 = floor(q);
	vec2 f  = q - i0;
	vec2 u  = f * f * (3.0 - 2.0 * f);
	float n00 = gsHash(i0.x,       i0.y,       seed);
	float n10 = gsHash(i0.x + 1.0, i0.y,       seed);
	float n01 = gsHash(i0.x,       i0.y + 1.0, seed);
	float n11 = gsHash(i0.x + 1.0, i0.y + 1.0, seed);
	return mix(mix(n00, n10, u.x), mix(n01, n11, u.x), u.y);
}

const float SEG_LEN_TARGET     = 22.0;
const float NOISE_AMP_ABS      = 4.0;
const float WIDTH_FACTOR       = 0.6;
const float TENT_HEIGHT_FACTOR = 0.45;
const float MIN_TRUNK_WIDTH    = 2.2;
const float MAX_TRUNK_WIDTH    = 4.2;
const float MAX_CAPACITY_REF   = 200.0;

const int   PLACEMENT_OVERSAMPLE = 2;
const int   MAX_GRID             = MAX_SEGMENTS * 2;
const float KINK_GAIN            = 0.15;

const float BRANCH_CHANCE                   = 0.85;
const float BRANCH_LEN_MIN                  = 6.0;
const float BRANCH_LEN_MAX                  = 8.0;
const float BRANCH_ANGLE_MIN                = 1.2;
const float BRANCH_ANGLE_MAX                = 1.5;
const float BRANCH_WIDTH                    = 2.1;
const float BRANCH_WIDTH_TWIG_LENGTH_FACTOR = 2.0;

const float CENTERLINE_CLEAR = 0.0;
const float TWIG_CLEAR       = 0.3;
const float SIDE_CLEAR       = 0.4;

const float ARC_PROBE_DIST   = 35.0;
const float ARC_MAX_DEV_FRAC = 0.18;
const float ARC_DH_SAT       = 6.0;
const float ARC_MIN_LEN      = 80.0;

float cableArcDh(vec2 a, vec2 d, vec2 perpAB, float lenAB) {
	if (lenAB <= ARC_MIN_LEN) return 0.0;
	float dhSum = 0.0;
	for (int j = 0; j < 5; j++) {
		float tj = (float(j) + 0.5) * (1.0 / 5.0);
		vec2 mj = a + d * tj;
		float hL = heightAtWorldPos(mj - perpAB * ARC_PROBE_DIST);
		float hR = heightAtWorldPos(mj + perpAB * ARC_PROBE_DIST);
		dhSum += (hR - hL);
	}
	return dhSum * (1.0 / 5.0);
}

vec2 arcBiasedCenter(vec2 a, vec2 d, vec2 perpAB, float t, float lenAB, float dh) {
	vec2 base = a + d * t;
	if (lenAB <= ARC_MIN_LEN) return base;
	float tent = 4.0 * t * (1.0 - t);
	float maxDev = lenAB * ARC_MAX_DEV_FRAC * tent;
	float pull = sign(dh) * maxDev * smoothstep(0.0, ARC_DH_SAT, abs(dh));
	return base - perpAB * pull;
}

vec2 wigglyCablePoint(vec2 a, vec2 d, vec2 perpAB, float t, float lenAB,
                      float arcDh, float effAmp, float seed) {
	vec2 base = arcBiasedCenter(a, d, perpAB, t, lenAB, arcDh);
	float n = gsValueNoise2(base, seed) * effAmp * gsNoiseScale(t);
	vec2 perpCanon = perpAB;
	if (perpCanon.x < 0.0 || (perpCanon.x == 0.0 && perpCanon.y < 0.0)) {
		perpCanon = -perpCanon;
	}
	return base + perpCanon * n;
}

float maxHeightInWindow(vec2 p, vec2 dirH, float window) {
	float yMax = heightAtWorldPos(p);
	yMax = max(yMax, heightAtWorldPos(p + dirH * (window * 0.30)));
	yMax = max(yMax, heightAtWorldPos(p - dirH * (window * 0.30)));
	yMax = max(yMax, heightAtWorldPos(p + dirH * (window * 0.55)));
	yMax = max(yMax, heightAtWorldPos(p - dirH * (window * 0.55)));
	yMax = max(yMax, heightAtWorldPos(p + dirH * (window * 0.85)));
	yMax = max(yMax, heightAtWorldPos(p - dirH * (window * 0.85)));
	return yMax;
}

vec3 cableNavg(vec2 a, vec2 d) {
	vec3 nAcc = vec3(0.0);
	for (int j = 0; j < 5; j++) {
		float tj = (float(j) + 0.5) * (1.0 / 5.0);
		nAcc += terrainNormal(a + d * tj);
	}
	return normalize(nAcc);
}

int placeRibbonVertices(vec2 a, vec2 d, vec2 perpAB, float lenAB, float arcDh,
                        float effAmp, float seed, int numSeg,
                        out int   idxArr[MAX_SEGMENTS + 1],
                        out float yBaseArr[MAX_SEGMENTS + 1],
                        out float alongArr[MAX_SEGMENTS + 1]) {
	vec2  dirH     = (lenAB > 0.0) ? d / lenAB : vec2(1.0, 0.0);
	int   G        = clamp(PLACEMENT_OVERSAMPLE * numSeg, 1, MAX_GRID);
	float gridStep = lenAB / float(G);

	float yCgrid[MAX_GRID + 1];
	for (int i = 0; i <= G; i++) {
		float tg = float(i) / float(G);
		vec2 pg = wigglyCablePoint(a, d, perpAB, tg, lenAB, arcDh, effAmp, seed);
		yCgrid[i] = maxHeightInWindow(pg, dirH, gridStep);
	}

	float cum[MAX_GRID + 1];
	cum[0] = 0.0;
	for (int i = 0; i < G; i++) {
		float sdL = (i   >= 1 && i   <= G - 1) ? abs(yCgrid[i-1] - 2.0*yCgrid[i]   + yCgrid[i+1]) : 0.0;
		float sdR = (i+1 >= 1 && i+1 <= G - 1) ? abs(yCgrid[i]   - 2.0*yCgrid[i+1] + yCgrid[i+2]) : 0.0;
		cum[i+1] = cum[i] + 1.0 + KINK_GAIN * 0.5 * (sdL + sdR);
	}
	float wStep = cum[G] / float(numSeg);

	int   gi      = 0;
	int   prevIdx = -1;
	for (int k = 0; k <= numSeg; k++) {
		float target = float(k) * wStep;
		while (gi < G && cum[gi+1] < target) gi++;
		int idx = gi;
		if (gi < G && (target - cum[gi]) > (cum[gi+1] - target)) idx = gi + 1;
		idx = min(max(idx, prevIdx + 1), G);
		prevIdx = idx;
		idxArr[k] = idx;
	}

	float along    = 0.0;
	vec3  prevBase = vec3(0.0);
	for (int k = 0; k <= numSeg; k++) {
		int iC = idxArr[k];
		int iL = (k > 0)      ? idxArr[k-1] : iC;
		int iR = (k < numSeg) ? idxArr[k+1] : iC;
		int lo = max(iC - int(float(iC - iL) * 0.55), 0);
		int hi = min(iC + int(float(iR - iC) * 0.55), G);
		float yB = yCgrid[iC];
		for (int i = lo; i <= hi; i++) {
			yB = max(yB, yCgrid[i]);
		}

		vec2 p    = wigglyCablePoint(a, d, perpAB, float(iC) / float(G), lenAB, arcDh, effAmp, seed);
		vec3 base = vec3(p.x, yB, p.y);
		if (k > 0) along += distance(prevBase, base);
		prevBase = base;

		yBaseArr[k] = yB;
		alongArr[k] = along;
	}
	return G;
}

void writeCulledVert(uint idx) {
	bakedVerts[idx].posAlong = vec4(0.0, 0.0, 0.0, CULLED_ALONG);
	bakedVerts[idx].tanSpawn = vec4(0.0);
}

void bakeTwig(uint outBase, vec2 a, vec2 d, vec2 perpAB, vec3 Navg,
              float halfMainW, float widthVal, float effAmp, float seed,
              float tCenter, float spawnAlongMain, int twigIdx, float arcDh, int numSeg,
              vec3 railPrev, vec3 railCenter) {
	float lenAB = length(d);
	vec2 spawn = wigglyCablePoint(a, d, perpAB, tCenter, lenAB, arcDh, effAmp, seed);

	float twigSeed = spawn.x * 7.13 + spawn.y * 3.77;
	float chance = gsHashU(spawn.x, spawn.y, twigSeed);
	if (chance > BRANCH_CHANCE) {
		writeCulledVert(outBase + 0u);
		writeCulledVert(outBase + 1u);
		writeCulledVert(outBase + 2u);
		return;
	}

	int effTwigIdx = twigIdx;
	float segParity = (((numSeg & 1) == 0) ? 1.0 : -1.0);
	float parity = (perpAB.y > 0.0 ? 1.0 : -1.0);
	if (segParity < 0.0 && parity < 0.0) {
		effTwigIdx += 1;
	}
	float side = (((effTwigIdx & 1) == 0) ? 1.0 : -1.0) * parity * (chance > BRANCH_CHANCE * 0.5 ? -1.0 : 1.0);

	float angleOff = BRANCH_ANGLE_MIN +
		gsHashU(spawn.x, spawn.y, twigSeed + 2.0) * (BRANCH_ANGLE_MAX - BRANCH_ANGLE_MIN);
	float bLen = BRANCH_LEN_MIN + widthVal * BRANCH_WIDTH_TWIG_LENGTH_FACTOR +
		gsHashU(spawn.x, spawn.y, twigSeed + 3.0) * (BRANCH_LEN_MAX - BRANCH_LEN_MIN);

	float twigW   = max(2.5, widthVal * BRANCH_WIDTH);
	float twigHWr = min(twigW, widthVal * 0.55) * BRANCH_WIDTH;

	vec3 N = terrainNormal(spawn);
	vec3 cableDirH = normalize(vec3(d.x, 0.0, d.y));
	vec3 T = normalize(cableDirH - dot(cableDirH, N) * N);
	vec3 B = normalize(cross(N, T));

	vec3 railTangent = railCenter - railPrev;
	float rtL = length(railTangent);
	railTangent = (rtL > 1e-4) ? railTangent / rtL : cableDirH;
	vec3 B_v = cross(vec3(0.0, 1.0, 0.0), railTangent);
	float bvL = length(B_v);
	B_v = (bvL > 1e-3) ? B_v / bvL : normalize(cross(vec3(0.0, 1.0, 0.0), cableDirH));
	if (dot(B, B_v) < 0.0) B = -B;

	float ca = cos(angleOff);
	float sa = sin(angleOff) * side;
	vec3 twigDir3D  = ca * T + sa * B;
	vec3 twigPerp3D = normalize(cross(N, twigDir3D));

	vec3 center3D = railCenter + Navg * CENTERLINE_CLEAR;
	vec3 root3D = center3D + B_v * (halfMainW * side);
	root3D.y = max(root3D.y, heightAtWorldPos(root3D.xz) + SIDE_CLEAR);
	root3D += Navg * TWIG_CLEAR;
	vec3 tip3D = root3D + twigDir3D * bLen;

	vec3 rootL = root3D - twigPerp3D * twigHWr;
	vec3 rootR = root3D + twigPerp3D * twigHWr;

	vec4 tanS = vec4(twigDir3D, spawnAlongMain);
	bakedVerts[outBase + 0u].posAlong = vec4(rootL, spawnAlongMain);
	bakedVerts[outBase + 0u].tanSpawn = tanS;
	bakedVerts[outBase + 1u].posAlong = vec4(rootR, spawnAlongMain);
	bakedVerts[outBase + 1u].tanSpawn = tanS;
	bakedVerts[outBase + 2u].posAlong = vec4(tip3D, spawnAlongMain + bLen);
	bakedVerts[outBase + 2u].tanSpawn = tanS;
}

void main() {
	uint edgeIdx = gl_GlobalInvocationID.x;
	if (edgeIdx >= uint(numEdges)) return;

	uint edgeVertBase = edgeIdx * uint(VERTS_PER_EDGE);
	CableEdge edge = cableEdges[edgeIdx];

	vec2 a = edge.endpoints.xy;
	vec2 b = edge.endpoints.zw;
	vec2 d = b - a;
	float lenAB = length(d);
	if (lenAB < 0.5) {
		for (int v = 0; v < VERTS_PER_EDGE; v++) {
			writeCulledVert(edgeVertBase + uint(v));
		}
		return;
	}

	vec2 dirAB  = d / lenAB;
	vec2 perpAB = vec2(-dirAB.y, dirAB.x);

	float cap   = edge.cableData.x;
	vec3  gridD = edge.gridData.xyz;
	int   slot  = int(edge.cableData.w);
	bool  isGhostEdge = gridD.z < -0.5;

	float widthVal = MIN_TRUNK_WIDTH +
		clamp(cap / MAX_CAPACITY_REF, 0.0, 1.0) * (MAX_TRUNK_WIDTH - MIN_TRUNK_WIDTH);
	float halfW  = widthVal * WIDTH_FACTOR;
	float effAmp = NOISE_AMP_ABS * (lenAB < 80.0 ? (lenAB / 80.0) : 1.0);
	float seed   = (a.x + b.x) * 0.215 + (a.y + b.y) * 0.621;

	float len3D = 0.0;
	float curv  = 0.0;
	{
		float h0 = heightAtWorldPos(a) + 2.0;
		vec3 prev3 = vec3(a.x, h0, a.y);
		float prevDy = 0.0;
		for (int j = 1; j <= 6; j++) {
			float tj = float(j) * (1.0 / 6.0);
			vec2 bj = a + d * tj;
			float hj = heightAtWorldPos(bj) + 2.0;
			vec3 p3 = vec3(bj.x, hj, bj.y);
			len3D += distance(p3, prev3);
			float dy = hj - prev3.y;
			if (j > 1) curv += abs(dy - prevDy);
			prevDy = dy;
			prev3 = p3;
		}
	}

	int baseSeg = int(len3D / SEG_LEN_TARGET + 0.5);
	int curvSeg = int(curv * (1.0 / 6.0));
	int numSeg  = clamp(baseSeg + curvSeg, 1, MAX_SEGMENTS);

	float arcDh = isGhostEdge ? 0.0 : cableArcDh(a, d, perpAB, lenAB);
	float lenPerSeg = (numSeg > 0) ? (len3D / float(numSeg)) : 1.0;

	// Coverage SSBO update — once per edge per frame when ghosts are enabled.
	if (slot >= 0 && ghostsEnabled >= 0.5) {
		int n = min(numSeg, 24);
		uint fullMask = (n >= 32) ? 0xFFFFFFFFu : ((1u << uint(n)) - 1u);
		uint cur = cableCoverage[slot].x;
		bool skip = isGhostEdge ? (cur == 0u) : ((cur & fullMask) == fullMask);
		if (!skip) {
			uint setMask = 0u;
			uint clrMask = 0u;
			for (int i = 0; i < n; i++) {
				float t = (float(i) + 0.5) / float(numSeg);
				vec2 p = wigglyCablePoint(a, d, perpAB, t, lenAB, arcDh, effAmp, seed);
				vec2 losUV = clamp(p, vec2(0.0), mapSize.xy) / mapSize.xy;
				float los = textureLod(infoTex, losUV, 0.0).r;
				if (los >= 0.5) {
					if (isGhostEdge) clrMask |= (1u << uint(i));
					else             setMask |= (1u << uint(i));
				}
			}
			if (setMask != 0u) atomicOr (cableCoverage[slot].x,  setMask);
			if (clrMask != 0u) atomicAnd(cableCoverage[slot].x, ~clrMask);
		}
	}

	// Single adaptive placement pass shared by both tent slopes and all 3 twigs.
	int   idxArr[MAX_SEGMENTS + 1];
	float yBaseArr[MAX_SEGMENTS + 1];
	float alongArr[MAX_SEGMENTS + 1];
	int   G = placeRibbonVertices(a, d, perpAB, lenAB, arcDh, effAmp, seed, numSeg,
	                              idxArr, yBaseArr, alongArr);

	vec3 Navg        = cableNavg(a, d);
	vec3 cableDirH_g = normalize(vec3(d.x, 0.0, d.y));
	vec3 B_fallback  = normalize(cross(vec3(0.0, 1.0, 0.0), cableDirH_g));
	float tentHeight = halfW * TENT_HEIGHT_FACTOR;

	vec3 prev3D    = vec3(0.0);
	vec3 lastOuterL = vec3(0.0);
	vec3 lastApex   = vec3(0.0);
	vec3 lastOuterR = vec3(0.0);
	vec3 lastTan    = cableDirH_g;
	float lastAlong = 0.0;

	for (int k = 0; k <= numSeg; k++) {
		float t = float(idxArr[k]) / float(G);
		vec2  p = wigglyCablePoint(a, d, perpAB, t, lenAB, arcDh, effAmp, seed);
		float along = alongArr[k];
		vec3 center3D = vec3(p.x, yBaseArr[k], p.y) + Navg * CENTERLINE_CLEAR;

		vec3 vtxTangent;
		if (k == 0) {
			vtxTangent = cableDirH_g;
		} else {
			vtxTangent = center3D - prev3D;
			float vtL = length(vtxTangent);
			vtxTangent = (vtL > 1e-4) ? vtxTangent / vtL : cableDirH_g;
		}

		vec3 B_v = cross(vec3(0.0, 1.0, 0.0), vtxTangent);
		float bvL = length(B_v);
		B_v = (bvL > 1e-3) ? B_v / bvL : B_fallback;

		vec3 outerL = center3D - B_v * halfW;
		outerL.y = max(outerL.y, heightAtWorldPos(outerL.xz) + SIDE_CLEAR);
		vec3 outerR = center3D + B_v * halfW;
		outerR.y = max(outerR.y, heightAtWorldPos(outerR.xz) + SIDE_CLEAR);

		vec3 edgeMid = 0.5 * (outerL + outerR);
		vec3 apexPos = edgeMid + Navg * tentHeight;
		apexPos.y = max(apexPos.y, max(outerL.y, outerR.y));

		prev3D = center3D;
		lastOuterL = outerL;
		lastApex   = apexPos;
		lastOuterR = outerR;
		lastTan    = vtxTangent;
		lastAlong  = along;

		uint sBase = edgeVertBase + uint(k * 3);
		vec4 tanS = vec4(vtxTangent, lenPerSeg);
		bakedVerts[sBase + 0u].posAlong = vec4(outerL,  along);
		bakedVerts[sBase + 0u].tanSpawn = tanS;
		bakedVerts[sBase + 1u].posAlong = vec4(apexPos, along);
		bakedVerts[sBase + 1u].tanSpawn = tanS;
		bakedVerts[sBase + 2u].posAlong = vec4(outerR,  along);
		bakedVerts[sBase + 2u].tanSpawn = tanS;
	}

	// Repeat the final station for unused tail segments so excess triangles have zero area.
	vec4 tailTan = vec4(lastTan, lenPerSeg);
	for (int k = numSeg + 1; k <= MAX_SEGMENTS; k++) {
		uint sBase = edgeVertBase + uint(k * 3);
		bakedVerts[sBase + 0u].posAlong = vec4(lastOuterL, lastAlong);
		bakedVerts[sBase + 0u].tanSpawn = tailTan;
		bakedVerts[sBase + 1u].posAlong = vec4(lastApex,   lastAlong);
		bakedVerts[sBase + 1u].tanSpawn = tailTan;
		bakedVerts[sBase + 2u].posAlong = vec4(lastOuterR, lastAlong);
		bakedVerts[sBase + 2u].tanSpawn = tailTan;
	}

	// Twigs: skipped for ghost edges or very short cables.
	int expectedTwigs = isGhostEdge ? 0 : clamp(int(len3D / 85.0 + 0.5), 0, TWIG_SLOTS);
	for (int twigIdx = 0; twigIdx < TWIG_SLOTS; twigIdx++) {
		uint twigBase = edgeVertBase + uint(TENT_VERTS + twigIdx * 3);
		if (twigIdx >= expectedTwigs || numSeg < 2) {
			writeCulledVert(twigBase + 0u);
			writeCulledVert(twigBase + 1u);
			writeCulledVert(twigBase + 2u);
		} else {
			float tCenterRaw = 0.15 + (float(twigIdx) + 0.5) * (0.7 / float(expectedTwigs));
			int   bestK   = 1;
			float bestErr = 1e9;
			for (int k = 1; k <= numSeg - 1; k++) {
				float err = abs(float(idxArr[k]) / float(G) - tCenterRaw);
				if (err < bestErr) { bestErr = err; bestK = k; }
			}
			float tCenter        = float(idxArr[bestK]) / float(G);
			float spawnAlongMain = alongArr[bestK];
			float tPrev          = float(idxArr[bestK - 1]) / float(G);
			vec2 pC = wigglyCablePoint(a, d, perpAB, tCenter, lenAB, arcDh, effAmp, seed);
			vec2 pP = wigglyCablePoint(a, d, perpAB, tPrev,   lenAB, arcDh, effAmp, seed);
			vec3 railCenter = vec3(pC.x, yBaseArr[bestK],     pC.y);
			vec3 railPrev   = vec3(pP.x, yBaseArr[bestK - 1], pP.y);
			bakeTwig(twigBase, a, d, perpAB, Navg, halfW, widthVal, effAmp, seed,
			         tCenter, spawnAlongMain, twigIdx, arcDh, numSeg,
			         railPrev, railCenter);
		}
	}
}
