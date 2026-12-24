-- Shared visual tuning parameters for linked HQ hex shields (ShieldSphereColorHQHex).
-- Consumed by both lups/ParticleClasses/ShieldSphereColorHQHex.lua (live GLSL uCfg[] uniforms)
-- and LuaUI/Widgets/gfx_shield_visuals_menu.lua (Settings -> Graphics -> Effects -> Shield Visuals).

local PARAMS = {
	-- Static Glass Reflection & Haze (Procedural Sky, Zero Terrain/Cubemap Lag)
	{ key = "GLASS_SHEEN_GAIN",     optKey = "glass_sheen_gain",     group = "Static Glass Reflection & Haze", label = "Glass Sky Reflection Gain", default = 0.57,   min = 0.00,  max = 1.50,  step = 0.01,   desc = "Overall strength of the static procedural sky & cloud glass reflection on exterior dome walls." },
	{ key = "GLASS_SPEC_GAIN",      optKey = "glass_spec_gain",      group = "Static Glass Reflection & Haze", label = "Glass Sun Highlight Gain",  default = 0.50,   min = 0.00,  max = 1.50,  step = 0.01,   desc = "Strength of the glossy sun specular highlight on the curved upper dome shoulder." },
	{ key = "GLASS_FRES_POW",       optKey = "glass_fres_pow",       group = "Static Glass Reflection & Haze", label = "Glass Fresnel Power",       default = 2.40,   min = 0.50,  max = 6.00,  step = 0.05,   desc = "Higher values keep the dome center clear while concentrating glass reflection along curved shoulders." },
	{ key = "GLASS_FRES_F0",        optKey = "glass_fres_f0",        group = "Static Glass Reflection & Haze", label = "Glass Base Reflectivity",   default = 0.035,  min = 0.00,  max = 0.25,  step = 0.005,  desc = "Subtle base glass reflectivity when looking straight through the center of the dome." },
	{ key = "GLASS_TINT_MIX",       optKey = "glass_tint_mix",       group = "Static Glass Reflection & Haze", label = "Glass Shield Tint Mix",     default = 0.28,   min = 0.00,  max = 1.00,  step = 0.02,   desc = "Blends the static sky reflection from crisp sky-white (0) toward shield energy color (1)." },
	{ key = "GLASS_BOT_START",      optKey = "glass_bot_start",      group = "Static Glass Reflection & Haze", label = "Glass Bottom Fade Start",   default = 0.16,   min = 0.00,  max = 0.80,  step = 0.02,   desc = "Dome elevation (0 = ground, 1 = zenith) where the lower glass reflection begins fading in." },
	{ key = "HAZE_BASE",            optKey = "haze_base",            group = "Static Glass Reflection & Haze", label = "Interior Haze Base",        default = 0.025,  min = 0.00,  max = 0.20,  step = 0.005,  desc = "Faint additive fill across the facing dome interior." },
	{ key = "HAZE_FRES",            optKey = "haze_fres",            group = "Static Glass Reflection & Haze", label = "Interior Haze Fresnel",     default = 0.055,  min = 0.00,  max = 0.30,  step = 0.005,  desc = "Additional additive interior haze rising toward grazing angles." },
	{ key = "HAZE_COLOR_WHITE_MIX", optKey = "haze_color_white_mix", group = "Static Glass Reflection & Haze", label = "Interior Haze Whiteness",   default = 0.60,   min = 0.00,  max = 1.00,  step = 0.02,   desc = "Mixes interior haze tint toward white." },

	-- Semi-Fusion (Same-AllyTeam Overlap)
	{ key = "FUSE_RIM_WIDE_INT",    optKey = "fuse_rim_wide_int",    group = "Semi-Fusion (Same AllyTeam)", label = "Internal Wide Rim Mult",    default = 0.44, min = 0.00, max = 1.00, step = 0.02, desc = "Multiplier on the wide colored rim for walls buried inside an allied shield." },
	{ key = "FUSE_RIM_TIGHT_INT",   optKey = "fuse_rim_tight_int",   group = "Semi-Fusion (Same AllyTeam)", label = "Internal Tight Rim Mult",   default = 0.22, min = 0.00, max = 1.00, step = 0.02, desc = "Multiplier on the hot outer silhouette edge inside an allied shield." },
	{ key = "FUSE_HEX_INT",         optKey = "fuse_hex_int",         group = "Semi-Fusion (Same AllyTeam)", label = "Internal Hex Mult",         default = 0.38, min = 0.00, max = 1.00, step = 0.02, desc = "Multiplier on hex line brightness for overlapping internal dome walls." },
	{ key = "FUSE_SEAM_CORE_INT",   optKey = "fuse_seam_core_int",   group = "Semi-Fusion (Same AllyTeam)", label = "Internal Ground Core Mult", default = 0.12, min = 0.00, max = 1.00, step = 0.02, desc = "Multiplier on the white-hot ground ring core inside allied overlap." },
	{ key = "FUSE_SEAM_GLOW_INT",   optKey = "fuse_seam_glow_int",   group = "Semi-Fusion (Same AllyTeam)", label = "Internal Ground Glow Mult", default = 0.00, min = 0.00, max = 1.00, step = 0.02, desc = "Multiplier on the colored ground ring glow inside allied overlap." },
	{ key = "FUSE_HAZE_INT",        optKey = "fuse_haze_int",        group = "Semi-Fusion (Same AllyTeam)", label = "Internal Haze Mult",        default = 0.14, min = 0.00, max = 1.00, step = 0.02, desc = "Multiplier on interior haze/cell shimmer inside allied overlap." },
	{ key = "FUSE_JOIN_GAIN",       optKey = "fuse_join_gain",       group = "Semi-Fusion (Same AllyTeam)", label = "Junction Seam Strength",    default = 0.24, min = 0.00, max = 2.00, step = 0.04, desc = "Brightness of the 3D plasma weld seam where overlapping allied domes intersect." },

	-- Funnelweb & Pavise Plasma (Unlinked, No Hexagons)
	{ key = "PLASMA_FLOW_SPEED",    optKey = "plasma_flow_speed",    group = "Funnelweb & Pavise Plasma", label = "Plasma Flow Speed",         default = 1.00, min = 0.00, max = 4.00,  step = 0.05, desc = "Animation speed of smooth roiling plasma currents on Funnelweb and Pavise." },
	{ key = "PLASMA_SCALE",         optKey = "plasma_scale",         group = "Funnelweb & Pavise Plasma", label = "Plasma Pattern Scale",      default = 2.50, min = 0.80, max = 8.00,  step = 0.10, desc = "Spatial frequency of the roiling plasma bands (higher = finer ribbons)." },
	{ key = "PLASMA_WARP_AMP",      optKey = "plasma_warp_amp",      group = "Funnelweb & Pavise Plasma", label = "Plasma Swirl Warp",         default = 0.46, min = 0.00, max = 1.50,  step = 0.02, desc = "Domain-warp swirl distortion of the calm flowing plasma ribbons." },
	{ key = "PLASMA_LINE_SHARP",    optKey = "plasma_line_sharp",    group = "Funnelweb & Pavise Plasma", label = "Calm Line Sharpness",       default = 3.40, min = 1.20, max = 8.00,  step = 0.10, desc = "Exponent controlling ribbon crispness when calm (higher = thinner, sleeker lines)." },
	{ key = "PLASMA_FRONT_GAIN",    optKey = "plasma_front_gain",    group = "Funnelweb & Pavise Plasma", label = "Front Plasma Brightness",   default = 1.90, min = 0.00, max = 6.00,  step = 0.05, desc = "Brightness multiplier of roiling plasma on the near dome face." },
	{ key = "PLASMA_BACK_GAIN",     optKey = "plasma_back_gain",     group = "Funnelweb & Pavise Plasma", label = "Back Plasma Brightness",    default = 1.60, min = 0.00, max = 4.00,  step = 0.05, desc = "Brightness multiplier of roiling plasma on the far dome wall." },
	{ key = "PLASMA_VEIL_GAIN",     optKey = "plasma_veil_gain",     group = "Funnelweb & Pavise Plasma", label = "Plasma Soft Veil",          default = 0.26, min = 0.00, max = 1.00,  step = 0.02, desc = "Soft cloudy plasma fill behind the brighter roiling ribbons." },
	{ key = "PLASMA_DISRUPT_WARP",  optKey = "plasma_disrupt_warp",  group = "Funnelweb & Pavise Plasma", label = "Disrupted Line Warp",       default = 0.44, min = 0.00, max = 1.50,  step = 0.02, desc = "Turbulent distortion breaking up smooth lines during Funnelweb no-charge cooldown and on Pavise." },
	{ key = "PLASMA_DISRUPT_FREQ",  optKey = "plasma_disrupt_freq",  group = "Funnelweb & Pavise Plasma", label = "Disrupted Noise Scale",     default = 12.5, min = 4.00, max = 28.00, step = 0.50, desc = "Spatial frequency of fine noisy filaments when disrupted." },
	{ key = "PLASMA_DISRUPT_GAIN",  optKey = "plasma_disrupt_gain",  group = "Funnelweb & Pavise Plasma", label = "Disrupted Noise Intensity", default = 0.70, min = 0.00, max = 2.50,  step = 0.05, desc = "Strength of crackling high-frequency noise during Funnelweb no-charge cooldown and on Pavise." },

	-- Rim & Ground Seam
	{ key = "RIM_WIDE_POWER",       optKey = "rim_wide_power",       group = "Rim & Ground Seam", label = "Wide Rim Power",         default = 2.10,  min = 0.50, max = 8.00,  step = 0.10, desc = "Fresnel exponent for the soft colored outer rim band (higher = narrower)." },
	{ key = "RIM_WIDE_GAIN",        optKey = "rim_wide_gain",        group = "Rim & Ground Seam", label = "Wide Rim Gain",          default = 1.00,  min = 0.00, max = 2.00,  step = 0.02, desc = "Intensity of the soft colored outer rim band." },
	{ key = "RIM_TIGHT_POWER",      optKey = "rim_tight_power",      group = "Rim & Ground Seam", label = "Tight Rim Power",        default = 9.20,  min = 1.00, max = 16.00, step = 0.20, desc = "Fresnel exponent for the crisp hot limb line (higher = thinner)." },
	{ key = "RIM_TIGHT_GAIN",       optKey = "rim_tight_gain",       group = "Rim & Ground Seam", label = "Tight Rim Gain",         default = 1.00,  min = 0.00, max = 2.50,  step = 0.05, desc = "Intensity of the crisp hot limb line." },
	{ key = "HOTSPOT_COUNT",        optKey = "hotspot_count",        group = "Rim & Ground Seam", label = "Ground Hotspot Count",   default = 6,     min = 0,    max = 8,     step = 1,    isInt = true, desc = "Number of drifting discharge hotspots modulating ground contact brightness." },
	{ key = "HOTSPOT_AURA_PX",      optKey = "hotspot_aura_px",      group = "Rim & Ground Seam", label = "Ground Aura Width (px)", default = 36.0,  min = 2.0,  max = 60.0,  step = 1.0,  desc = "Outer screen-pixel bloom radius of the ground contact seam at hotspots." },
	{ key = "GROUND_SEAM_WIDTH",    optKey = "ground_seam_width",    group = "Rim & Ground Seam", label = "Ground Line Width (px)", default = 2.40,  min = 0.50, max = 8.00,  step = 0.10, desc = "Base screen-pixel thickness of the ground contact seam (applies even when hotspots are off)." },
	{ key = "GROUND_SEAM_GAIN",     optKey = "ground_seam_gain",     group = "Rim & Ground Seam", label = "Ground Line Brightness", default = 0.58,  min = 0.00, max = 2.00,  step = 0.02, desc = "Overall brightness multiplier for the ground contact line and glow band." },
	{ key = "GROUND_SEAM_WHITE",    optKey = "ground_seam_white",    group = "Rim & Ground Seam", label = "Ground Line Whiteness",  default = 0.35,  min = 0.00, max = 1.00,  step = 0.05, desc = "Blends the ground contact line from shield hue (0) toward stark white (1)." },

	-- Impact Flash (Inward Ripple & Grid Distortion)
	{ key = "HIT_RADIUS_MULT",      optKey = "hit_radius_mult",      group = "Impact Flash", label = "Impact Radius Scale",       default = 5.40,  min = 1.00, max = 9.00,  step = 0.10, desc = "Angular size multiplier of the localized shield impact ripple." },
	{ key = "HIT_DECAY_POW",        optKey = "hit_decay_pow",        group = "Impact Flash", label = "Impact Fade Curve",         default = 1.15,  min = 0.40, max = 3.50,  step = 0.05, desc = "Brightness falloff exponent as hit AoE decays (higher = crisper fadeout)." },
	{ key = "HIT_WARP_GAIN",        optKey = "hit_warp_gain",        group = "Impact Flash", label = "Impact Grid Distortion",    default = 1.15,  min = 0.00, max = 2.50,  step = 0.05, desc = "Strength of the inward-pulsing hex/plasma grid distortion around projectile hits." },
	{ key = "HIT_HEX_GAIN",         optKey = "hit_hex_gain",         group = "Impact Flash", label = "Impact Hex Illumination",   default = 1.45,  min = 0.00, max = 3.00,  step = 0.05, desc = "Brightness of warped hex edges and plasma filaments lit around an impact." },
	{ key = "HIT_CORE_GAIN",        optKey = "hit_core_gain",        group = "Impact Flash", label = "Impact Core Flash",         default = 0.25,  min = 0.00, max = 2.00,  step = 0.05, desc = "Tinted energy flash at the impact center (kept subtle so the warped grid stays readable)." },

	-- Hex Lattice
	{ key = "HEX_SIZE",             optKey = "hex_size",             group = "Hex Lattice", label = "Area Shield Hex Size",     default = 1.00,  min = 0.25,  max = 2.00,  step = 0.05,  desc = "Scales hexagon cell size on large/area shields like Aegis, Aspis, and Nebula (smaller = finer honeycomb)." },
	{ key = "HEX_SIZE_SMALL",       optKey = "hex_size_small",       group = "Hex Lattice", label = "Small Shield Hex Size",    default = 1.00,  min = 0.25,  max = 2.00,  step = 0.05,  desc = "Scales hexagon cell size on small/mobile shields like Thug, Convict, Felon, and personal Comm shields (smaller = finer honeycomb)." },
	{ key = "HEX_N_AROUND_MIN",     optKey = "hex_n_around_min",     group = "Hex Lattice", label = "Min Hexes Around",         default = 8,     min = 6,     max = 60,    step = 1,     isInt = true, desc = "Lower clamp on integer hex cells around dome circumference." },
	{ key = "HEX_N_AROUND_MAX",     optKey = "hex_n_around_max",     group = "Hex Lattice", label = "Max Hexes Around",         default = 128,   min = 16,    max = 200,   step = 2,     isInt = true, desc = "Upper clamp on integer hex cells around dome circumference (allows dense small hexes on large domes)." },
	{ key = "HEX_AA_FW_MIN",        optKey = "hex_aa_fw_min",        group = "Hex Lattice", label = "Hex AA Width Min",         default = 0.004, min = 0.001, max = 0.030, step = 0.001, desc = "Lower clamp on screen-pixel filter width in hex-cell units (close-up sharpness floor)." },
	{ key = "HEX_AA_FW_MAX",        optKey = "hex_aa_fw_max",        group = "Hex Lattice", label = "Hex AA Width Max",         default = 0.220, min = 0.020, max = 0.500, step = 0.005, desc = "Upper clamp on screen-pixel filter width in hex-cell units (prevents line bloat on small or distant hexes)." },
	{ key = "HEX_AA_FADE_START",    optKey = "hex_aa_fade_start",    group = "Hex Lattice", label = "Hex Sub-Pixel Fade Start", default = 0.180, min = 0.040, max = 0.500, step = 0.010, desc = "Pixel-to-cell ratio where sub-pixel hex anti-aliasing fadeout begins when zoomed out." },
	{ key = "HEX_AA_FADE_END",      optKey = "hex_aa_fade_end",      group = "Hex Lattice", label = "Hex Sub-Pixel Fade End",   default = 0.380, min = 0.080, max = 0.800, step = 0.010, desc = "Pixel-to-cell ratio where sub-pixel hex lines finish fading out to prevent zoomed-out moire." },
	{ key = "FRONT_HEX_GAIN",       optKey = "front_hex_gain",       group = "Hex Lattice", label = "Front Hex Brightness",     default = 0.22,  min = 0.00,  max = 0.80,  step = 0.01,  desc = "Brightness of near-face hexagon lines." },
	{ key = "FRONT_HEX_PX",         optKey = "front_hex_px",         group = "Hex Lattice", label = "Front Hex Width (px)",     default = 0.95, min = 0.10, max = 2.50, step = 0.05, desc = "Screen-pixel thickness of near-face hexagon lines." },
	{ key = "FRONT_HEX_FRES_MIN",   optKey = "front_hex_fres_min",   group = "Hex Lattice", label = "Front Hex Center Mult",    default = 0.25, min = 0.00, max = 1.50, step = 0.05, desc = "Near-face hex brightness multiplier when facing the camera directly." },
	{ key = "FRONT_HEX_FRES_MAX",   optKey = "front_hex_fres_max",   group = "Hex Lattice", label = "Front Hex Limb Mult",      default = 0.75, min = 0.00, max = 2.00, step = 0.05, desc = "Near-face hex brightness multiplier at grazing silhouette angles." },
	{ key = "BACK_HEX_GAIN",        optKey = "back_hex_gain",        group = "Hex Lattice", label = "Back Hex Brightness",      default = 0.15, min = 0.00, max = 0.80, step = 0.01, desc = "Brightness of far-wall hexagon lines." },
	{ key = "BACK_HEX_PX",          optKey = "back_hex_px",          group = "Hex Lattice", label = "Back Hex Width (px)",      default = 0.95, min = 0.10, max = 2.50, step = 0.05, desc = "Screen-pixel thickness of far-wall hexagon lines." },
	{ key = "BACK_HEX_FRES_MIN",    optKey = "back_hex_fres_min",    group = "Hex Lattice", label = "Back Hex Center Mult",     default = 0.55, min = 0.00, max = 1.50, step = 0.05, desc = "Far-wall hex brightness multiplier when facing the camera directly." },
	{ key = "BACK_HEX_FRES_MAX",    optKey = "back_hex_fres_max",    group = "Hex Lattice", label = "Back Hex Limb Mult",       default = 1.00, min = 0.00, max = 2.00, step = 0.05, desc = "Far-wall hex brightness multiplier at grazing silhouette angles." },
	{ key = "GLOW_WIDTH_MULT",      optKey = "glow_width_mult",      group = "Hex Lattice", label = "Hex Halo Width Mult",      default = 3.60, min = 1.00, max = 8.00, step = 0.20, desc = "Width of the soft glow halo around each hex line relative to line width." },
	{ key = "GLOW_STRENGTH",        optKey = "glow_strength",        group = "Hex Lattice", label = "Hex Halo Strength",        default = 0.18, min = 0.00, max = 0.80, step = 0.01, desc = "Intensity of the soft glow halo around each hex line." },
	{ key = "HEX_COLOR_WHITE_MIX",  optKey = "hex_color_white_mix",  group = "Hex Lattice", label = "Hex Line Whiteness",       default = 0.62, min = 0.00, max = 1.00, step = 0.02, desc = "Mixes hex line tint toward white (0 = pure charge hue, 1 = white)." },

	-- Hex Electric Flow (Domain-Warped Jitter)
	{ key = "HEX_JITTER_SPEED",     optKey = "hex_jitter_speed",     group = "Hex Electric Flow", label = "Flow Speed",               default = 0.80,   min = 0.00, max = 4.00,  step = 0.05,   desc = "Animation speed of continuous tangent-space hex edge flow." },
	{ key = "HEX_JITTER_SHARP",     optKey = "hex_jitter_sharp",     group = "Hex Electric Flow", label = "Kink Sharpness",           default = 0.20,   min = 0.00, max = 1.00,  step = 0.02,   desc = "Blends smooth waves (0) toward sharp electric kinks (1)." },
	{ key = "HEX_JITTER_RIM_MIN",   optKey = "hex_jitter_rim_min",   group = "Hex Electric Flow", label = "Center Jitter Scale",      default = 0.50,   min = 0.00, max = 3.00,  step = 0.05,   desc = "Hex warp amplitude multiplier at the center of the dome." },
	{ key = "HEX_JITTER_RIM_MAX",   optKey = "hex_jitter_rim_max",   group = "Hex Electric Flow", label = "Rim & Base Jitter Scale",  default = 2.00,   min = 0.00, max = 4.00,  step = 0.05,   desc = "Hex warp amplitude multiplier near the silhouette rim and ground base." },
	{ key = "HEX_JITTER_FREQ0",     optKey = "hex_jitter_freq0",     group = "Hex Electric Flow", label = "Octave 0 Frequency",       default = 2.20,   min = 0.20, max = 8.00,  step = 0.10,   desc = "Spatial frequency of broad smooth hex undulation." },
	{ key = "HEX_JITTER_AMP0",      optKey = "hex_jitter_amp0",      group = "Hex Electric Flow", label = "Octave 0 Amplitude",       default = 0.0220, min = 0.00, max = 0.15,  step = 0.002,  desc = "Amplitude of broad smooth hex undulation." },
	{ key = "HEX_JITTER_FREQ1",     optKey = "hex_jitter_freq1",     group = "Hex Electric Flow", label = "Octave 1 Frequency",       default = 4.80,   min = 0.50, max = 16.0,  step = 0.10,   desc = "Spatial frequency of mid-scale electric hex warps." },
	{ key = "HEX_JITTER_AMP1",      optKey = "hex_jitter_amp1",      group = "Hex Electric Flow", label = "Octave 1 Amplitude",       default = 0.0440, min = 0.00, max = 0.15,  step = 0.002,  desc = "Amplitude of mid-scale electric hex warps." },
	{ key = "HEX_JITTER_FREQ2",     optKey = "hex_jitter_freq2",     group = "Hex Electric Flow", label = "Octave 2 Frequency",       default = 10.50,  min = 1.00, max = 24.0,  step = 0.25,   desc = "Spatial frequency of fine close-up micro-crackle." },
	{ key = "HEX_JITTER_AMP2",      optKey = "hex_jitter_amp2",      group = "Hex Electric Flow", label = "Octave 2 Center Amp",      default = 0.0050, min = 0.00, max = 0.05,  step = 0.0005, desc = "Amplitude of fine close-up micro-crackle in dome center." },
	{ key = "HEX_JITTER_AMP2_RIM",  optKey = "hex_jitter_amp2_rim",  group = "Hex Electric Flow", label = "Octave 2 Rim Amp",         default = 0.0065, min = 0.00, max = 0.05,  step = 0.0005, desc = "Amplitude of fine close-up micro-crackle near rim and base." },

	-- Shield Pop Tear (Top-Down Containment Failure)
	{ key = "POP_ENABLED",          optKey = "pop_enabled",          group = "Shield Pop Tear",   label = "Enable Shield Pop Tear",   default = 1,      min = 0,    max = 1,     step = 1,      isInt = true, desc = "Play a top-down collapse animation when Funnelweb/Pavise drains to 0, or when any active shield is EMPed, disarmed, or destroyed." },
	{ key = "POP_DURATION",         optKey = "pop_duration",         group = "Shield Pop Tear",   label = "Tear Duration (s)",        default = 0.95,   min = 0.20, max = 2.50,  step = 0.05,   desc = "Duration in seconds for the shield collapse rupture to fade across the dome (higher = slower)." },
	{ key = "POP_SEAM_GAIN",        optKey = "pop_seam_gain",        group = "Shield Pop Tear",   label = "Tear Seam Brightness",     default = 1.00,   min = 0.00, max = 2.50,  step = 0.05,   desc = "Brightness multiplier on the glowing fracture seam along the tearing edge." },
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
