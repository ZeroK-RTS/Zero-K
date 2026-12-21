-- Shared visual tuning parameters for linked HQ hex shields (ShieldSphereColorHQHex).
-- Consumed by both lups/ParticleClasses/ShieldSphereColorHQHex.lua (live GLSL uCfg[] uniforms)
-- and LuaUI/Widgets/gfx_shield_visuals_menu.lua (Settings -> Graphics -> Effects -> Shield Visuals).

local PARAMS = {
	-- Glass Reflection & Haze
	{ key = "GLASS_ENV_GAIN",       optKey = "glass_env_gain",       group = "Glass Reflection & Haze", label = "Glass Reflection Gain",    default = 1.01,   min = 0.00,  max = 2.00,  step = 0.02,   desc = "Overall strength of curved skybox cubemap reflection on exterior dome surfaces." },
	{ key = "GLASS_FRES_POW",       optKey = "glass_fres_pow",       group = "Glass Reflection & Haze", label = "Glass Fresnel Power",      default = 1.94,   min = 0.50,  max = 6.00,  step = 0.05,   desc = "Higher values confine glass reflection closer to grazing edges (less bubbly center)." },
	{ key = "GLASS_FRES_F0",        optKey = "glass_fres_f0",        group = "Glass Reflection & Haze", label = "Glass Base Reflectivity",  default = 0.053,  min = 0.00,  max = 0.30,  step = 0.005,  desc = "Schlick F0 base reflectivity when looking straight through the center of the dome." },
	{ key = "GLASS_TINT_MIX",       optKey = "glass_tint_mix",       group = "Glass Reflection & Haze", label = "Glass Shield Tint Mix",    default = 0.31,   min = 0.00,  max = 1.00,  step = 0.02,   desc = "Blends cubemap reflection from raw map sky (0) toward shield energy color (1)." },
	{ key = "GLASS_ENV_WHITE",      optKey = "glass_env_white",      group = "Glass Reflection & Haze", label = "Glass Tint Whiteness",     default = 0.90,   min = 0.00,  max = 1.00,  step = 0.02,   desc = "Mixes the tinted glass target color toward white (0 = saturated shield hue, 1 = white)." },
	{ key = "GLASS_ENV_TILT",       optKey = "glass_env_tilt",       group = "Glass Reflection & Haze", label = "Glass Reflection Tilt",    default = -0.19,  min = -1.00, max = 1.00,  step = 0.02,   desc = "Vertical bias applied to cubemap reflection lookup vector." },
	{ key = "GLASS_BOT_START",      optKey = "glass_bot_start",      group = "Glass Reflection & Haze", label = "Glass Bottom Fade Start",  default = 0.26,   min = 0.00,  max = 0.90,  step = 0.02,   desc = "Dome elevation (0 = ground, 1 = zenith) where glass reflection begins fading in." },
	{ key = "GLASS_BOT_SOFT",       optKey = "glass_bot_soft",       group = "Glass Reflection & Haze", label = "Glass Bottom Fade Width",  default = 0.10,   min = 0.01,  max = 0.60,  step = 0.02,   desc = "Vertical transition softness for the lower glass reflection fade." },
	{ key = "HAZE_BASE",            optKey = "haze_base",            group = "Glass Reflection & Haze", label = "Interior Haze Base",       default = 0.02,   min = 0.00,  max = 0.20,  step = 0.005,  desc = "Faint additive fill across the facing dome interior." },
	{ key = "HAZE_FRES",            optKey = "haze_fres",            group = "Glass Reflection & Haze", label = "Interior Haze Fresnel",    default = 0.05,   min = 0.00,  max = 0.30,  step = 0.005,  desc = "Additional additive interior haze rising toward grazing angles." },
	{ key = "HAZE_COLOR_WHITE_MIX", optKey = "haze_color_white_mix", group = "Glass Reflection & Haze", label = "Interior Haze Whiteness",  default = 0.85,   min = 0.00,  max = 1.00,  step = 0.02,   desc = "Mixes interior haze tint toward white." },

	-- Semi-Fusion (Same-AllyTeam Overlap)
	{ key = "FUSE_RIM_WIDE_INT",    optKey = "fuse_rim_wide_int",    group = "Semi-Fusion (Same AllyTeam)", label = "Internal Wide Rim Mult",    default = 0.24, min = 0.00, max = 1.00, step = 0.02, desc = "Multiplier on the wide colored rim for walls buried inside an allied shield." },
	{ key = "FUSE_RIM_TIGHT_INT",   optKey = "fuse_rim_tight_int",   group = "Semi-Fusion (Same AllyTeam)", label = "Internal Tight Rim Mult",   default = 0.08, min = 0.00, max = 1.00, step = 0.02, desc = "Multiplier on the hot outer silhouette edge inside an allied shield." },
	{ key = "FUSE_HEX_INT",         optKey = "fuse_hex_int",         group = "Semi-Fusion (Same AllyTeam)", label = "Internal Hex Mult",         default = 0.26, min = 0.00, max = 1.00, step = 0.02, desc = "Multiplier on hex line brightness for overlapping internal dome walls." },
	{ key = "FUSE_SEAM_CORE_INT",   optKey = "fuse_seam_core_int",   group = "Semi-Fusion (Same AllyTeam)", label = "Internal Ground Core Mult", default = 0.08, min = 0.00, max = 1.00, step = 0.02, desc = "Multiplier on the white-hot ground ring core inside allied overlap." },
	{ key = "FUSE_SEAM_GLOW_INT",   optKey = "fuse_seam_glow_int",   group = "Semi-Fusion (Same AllyTeam)", label = "Internal Ground Glow Mult", default = 0.22, min = 0.00, max = 1.00, step = 0.02, desc = "Multiplier on the colored ground ring glow inside allied overlap." },
	{ key = "FUSE_HAZE_INT",        optKey = "fuse_haze_int",        group = "Semi-Fusion (Same AllyTeam)", label = "Internal Haze Mult",        default = 0.20, min = 0.00, max = 1.00, step = 0.02, desc = "Multiplier on interior haze/cell shimmer inside allied overlap." },
	{ key = "FUSE_JOIN_GAIN",       optKey = "fuse_join_gain",       group = "Semi-Fusion (Same AllyTeam)", label = "Junction Weld Accent",      default = 0.16, min = 0.00, max = 0.80, step = 0.02, desc = "Subtle tinted energy accent right along the 3D intersection curve of two allied domes." },

	-- Funnelweb & Pavise Plasma (Unlinked, No Hexagons)
	{ key = "PLASMA_FLOW_SPEED",    optKey = "plasma_flow_speed",    group = "Funnelweb & Pavise Plasma", label = "Plasma Flow Speed",         default = 1.00, min = 0.00, max = 4.00,  step = 0.05, desc = "Animation speed of smooth roiling plasma currents on Funnelweb and Pavise." },
	{ key = "PLASMA_SCALE",         optKey = "plasma_scale",         group = "Funnelweb & Pavise Plasma", label = "Plasma Pattern Scale",      default = 2.50, min = 0.80, max = 8.00,  step = 0.10, desc = "Spatial frequency of the roiling plasma bands (higher = finer ribbons)." },
	{ key = "PLASMA_WARP_AMP",      optKey = "plasma_warp_amp",      group = "Funnelweb & Pavise Plasma", label = "Plasma Swirl Warp",         default = 0.46, min = 0.00, max = 1.50,  step = 0.02, desc = "Domain-warp swirl distortion of the calm flowing plasma ribbons." },
	{ key = "PLASMA_LINE_SHARP",    optKey = "plasma_line_sharp",    group = "Funnelweb & Pavise Plasma", label = "Calm Line Sharpness",       default = 3.40, min = 1.20, max = 8.00,  step = 0.10, desc = "Exponent controlling ribbon crispness when calm (higher = thinner, sleeker lines)." },
	{ key = "PLASMA_FRONT_GAIN",    optKey = "plasma_front_gain",    group = "Funnelweb & Pavise Plasma", label = "Front Plasma Brightness",   default = 2.25, min = 0.00, max = 6.00,  step = 0.05, desc = "Brightness multiplier of roiling plasma on the near dome face." },
	{ key = "PLASMA_BACK_GAIN",     optKey = "plasma_back_gain",     group = "Funnelweb & Pavise Plasma", label = "Back Plasma Brightness",    default = 1.15, min = 0.00, max = 4.00,  step = 0.05, desc = "Brightness multiplier of roiling plasma on the far dome wall." },
	{ key = "PLASMA_VEIL_GAIN",     optKey = "plasma_veil_gain",     group = "Funnelweb & Pavise Plasma", label = "Plasma Soft Veil",          default = 0.26, min = 0.00, max = 1.00,  step = 0.02, desc = "Soft cloudy plasma fill behind the brighter roiling ribbons." },
	{ key = "PLASMA_DISRUPT_WARP",  optKey = "plasma_disrupt_warp",  group = "Funnelweb & Pavise Plasma", label = "Disrupted Line Warp",       default = 0.44, min = 0.00, max = 1.50,  step = 0.02, desc = "Turbulent distortion breaking up smooth lines during Funnelweb no-charge cooldown and on Pavise." },
	{ key = "PLASMA_DISRUPT_FREQ",  optKey = "plasma_disrupt_freq",  group = "Funnelweb & Pavise Plasma", label = "Disrupted Noise Scale",     default = 12.5, min = 4.00, max = 28.00, step = 0.50, desc = "Spatial frequency of fine noisy filaments when disrupted." },
	{ key = "PLASMA_DISRUPT_GAIN",  optKey = "plasma_disrupt_gain",  group = "Funnelweb & Pavise Plasma", label = "Disrupted Noise Intensity", default = 0.72, min = 0.00, max = 2.50,  step = 0.05, desc = "Strength of crackling high-frequency noise during Funnelweb no-charge cooldown and on Pavise." },

	-- Rim & Ground Seam
	{ key = "RIM_WIDE_POWER",       optKey = "rim_wide_power",       group = "Rim & Ground Seam", label = "Wide Rim Power",         default = 3.00,  min = 0.50, max = 8.00,  step = 0.10, desc = "Fresnel exponent for the soft colored outer rim band (higher = narrower)." },
	{ key = "RIM_WIDE_GAIN",        optKey = "rim_wide_gain",        group = "Rim & Ground Seam", label = "Wide Rim Gain",          default = 0.62,  min = 0.00, max = 2.00,  step = 0.02, desc = "Intensity of the soft colored outer rim band." },
	{ key = "RIM_TIGHT_POWER",      optKey = "rim_tight_power",      group = "Rim & Ground Seam", label = "Tight Rim Power",        default = 6.00,  min = 1.00, max = 16.00, step = 0.20, desc = "Fresnel exponent for the crisp hot limb line (higher = thinner)." },
	{ key = "RIM_TIGHT_GAIN",       optKey = "rim_tight_gain",       group = "Rim & Ground Seam", label = "Tight Rim Gain",         default = 1.05,  min = 0.00, max = 2.50,  step = 0.05, desc = "Intensity of the crisp hot limb line." },
	{ key = "HOTSPOT_COUNT",        optKey = "hotspot_count",        group = "Rim & Ground Seam", label = "Ground Hotspot Count",   default = 5,     min = 0,    max = 8,     step = 1,    isInt = true, desc = "Number of drifting discharge hotspots modulating ground contact brightness." },
	{ key = "HOTSPOT_AURA_PX",      optKey = "hotspot_aura_px",      group = "Rim & Ground Seam", label = "Ground Aura Width (px)", default = 26.0,  min = 2.0,  max = 60.0,  step = 1.0,  desc = "Outer screen-pixel bloom radius of the ground contact seam at hotspots." },

	-- Hex Lattice
	{ key = "FRONT_HEX_GAIN",       optKey = "front_hex_gain",       group = "Hex Lattice", label = "Front Hex Brightness",     default = 0.14, min = 0.00, max = 0.80, step = 0.01, desc = "Brightness of near-face hexagon lines." },
	{ key = "FRONT_HEX_PX",         optKey = "front_hex_px",         group = "Hex Lattice", label = "Front Hex Width (px)",     default = 0.60, min = 0.10, max = 2.50, step = 0.05, desc = "Screen-pixel thickness of near-face hexagon lines." },
	{ key = "FRONT_HEX_FRES_MIN",   optKey = "front_hex_fres_min",   group = "Hex Lattice", label = "Front Hex Center Mult",    default = 0.50, min = 0.00, max = 1.50, step = 0.05, desc = "Near-face hex brightness multiplier when facing the camera directly." },
	{ key = "FRONT_HEX_FRES_MAX",   optKey = "front_hex_fres_max",   group = "Hex Lattice", label = "Front Hex Limb Mult",      default = 1.00, min = 0.00, max = 2.00, step = 0.05, desc = "Near-face hex brightness multiplier at grazing silhouette angles." },
	{ key = "BACK_HEX_GAIN",        optKey = "back_hex_gain",        group = "Hex Lattice", label = "Back Hex Brightness",      default = 0.28, min = 0.00, max = 0.80, step = 0.01, desc = "Brightness of far-wall hexagon lines." },
	{ key = "BACK_HEX_PX",          optKey = "back_hex_px",          group = "Hex Lattice", label = "Back Hex Width (px)",      default = 0.60, min = 0.10, max = 2.50, step = 0.05, desc = "Screen-pixel thickness of far-wall hexagon lines." },
	{ key = "BACK_HEX_FRES_MIN",    optKey = "back_hex_fres_min",    group = "Hex Lattice", label = "Back Hex Center Mult",     default = 0.55, min = 0.00, max = 1.50, step = 0.05, desc = "Far-wall hex brightness multiplier when facing the camera directly." },
	{ key = "BACK_HEX_FRES_MAX",    optKey = "back_hex_fres_max",    group = "Hex Lattice", label = "Back Hex Limb Mult",       default = 1.00, min = 0.00, max = 2.00, step = 0.05, desc = "Far-wall hex brightness multiplier at grazing silhouette angles." },
	{ key = "GLOW_WIDTH_MULT",      optKey = "glow_width_mult",      group = "Hex Lattice", label = "Hex Halo Width Mult",      default = 3.00, min = 1.00, max = 8.00, step = 0.20, desc = "Width of the soft glow halo around each hex line relative to line width." },
	{ key = "GLOW_STRENGTH",        optKey = "glow_strength",        group = "Hex Lattice", label = "Hex Halo Strength",        default = 0.15, min = 0.00, max = 0.80, step = 0.01, desc = "Intensity of the soft glow halo around each hex line." },
	{ key = "HEX_COLOR_WHITE_MIX",  optKey = "hex_color_white_mix",  group = "Hex Lattice", label = "Hex Line Whiteness",       default = 0.71, min = 0.00, max = 1.00, step = 0.02, desc = "Mixes hex line tint toward white (0 = pure charge hue, 1 = white)." },

	-- Hex Electric Flow (Domain-Warped Jitter)
	{ key = "HEX_JITTER_SPEED",     optKey = "hex_jitter_speed",     group = "Hex Electric Flow", label = "Flow Speed",               default = 1.00,   min = 0.00, max = 4.00,  step = 0.05,   desc = "Animation speed of continuous tangent-space hex edge flow." },
	{ key = "HEX_JITTER_SHARP",     optKey = "hex_jitter_sharp",     group = "Hex Electric Flow", label = "Kink Sharpness",           default = 0.20,   min = 0.00, max = 1.00,  step = 0.02,   desc = "Blends smooth waves (0) toward sharp electric kinks (1)." },
	{ key = "HEX_JITTER_RIM_MIN",   optKey = "hex_jitter_rim_min",   group = "Hex Electric Flow", label = "Center Jitter Scale",      default = 0.48,   min = 0.00, max = 3.00,  step = 0.05,   desc = "Hex warp amplitude multiplier at the center of the dome." },
	{ key = "HEX_JITTER_RIM_MAX",   optKey = "hex_jitter_rim_max",   group = "Hex Electric Flow", label = "Rim & Base Jitter Scale",  default = 1.99,   min = 0.00, max = 4.00,  step = 0.05,   desc = "Hex warp amplitude multiplier near the silhouette rim and ground base." },
	{ key = "HEX_JITTER_FREQ0",     optKey = "hex_jitter_freq0",     group = "Hex Electric Flow", label = "Octave 0 Frequency",       default = 2.21,   min = 0.20, max = 8.00,  step = 0.10,   desc = "Spatial frequency of broad smooth hex undulation." },
	{ key = "HEX_JITTER_AMP0",      optKey = "hex_jitter_amp0",      group = "Hex Electric Flow", label = "Octave 0 Amplitude",       default = 0.0217, min = 0.00, max = 0.15,  step = 0.002,  desc = "Amplitude of broad smooth hex undulation." },
	{ key = "HEX_JITTER_FREQ1",     optKey = "hex_jitter_freq1",     group = "Hex Electric Flow", label = "Octave 1 Frequency",       default = 4.79,   min = 0.50, max = 16.0,  step = 0.10,   desc = "Spatial frequency of mid-scale electric hex warps." },
	{ key = "HEX_JITTER_AMP1",      optKey = "hex_jitter_amp1",      group = "Hex Electric Flow", label = "Octave 1 Amplitude",       default = 0.0443, min = 0.00, max = 0.15,  step = 0.002,  desc = "Amplitude of mid-scale electric hex warps." },
	{ key = "HEX_JITTER_FREQ2",     optKey = "hex_jitter_freq2",     group = "Hex Electric Flow", label = "Octave 2 Frequency",       default = 10.50,  min = 1.00, max = 24.0,  step = 0.25,   desc = "Spatial frequency of fine close-up micro-crackle." },
	{ key = "HEX_JITTER_AMP2",      optKey = "hex_jitter_amp2",      group = "Hex Electric Flow", label = "Octave 2 Center Amp",      default = 0.0050, min = 0.00, max = 0.05,  step = 0.0005, desc = "Amplitude of fine close-up micro-crackle in dome center." },
	{ key = "HEX_JITTER_AMP2_RIM",  optKey = "hex_jitter_amp2_rim",  group = "Hex Electric Flow", label = "Octave 2 Rim Amp",         default = 0.0066, min = 0.00, max = 0.05,  step = 0.0005, desc = "Amplitude of fine close-up micro-crackle near rim and base." },
}

local BY_KEY = {}
for i = 1, #PARAMS do
	local p = PARAMS[i]
	p.index = i -- 1-based Lua index; GLSL index is (i - 1)
	BY_KEY[p.key] = p
end

return {
	PARAMS = PARAMS,
	BY_KEY = BY_KEY,
}
