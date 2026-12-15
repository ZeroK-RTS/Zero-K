local unitLights = {
	zenith = {
		static = {
			{
				lightType = 'shaft',
				pieceName = '', -- attach to unit origin (pieceIndex = 0)
				lightConfig = {
					posx = 0, posy = 122, posz = 0, radius = 210,
					coreRadius = 28, occlBias = 18, pulseFreq = 1.3,
					r = 1.00, g = 0.34, b = 0.92, a = 0.95,
					lifetime = 0, sustain = 0,
				},
			},
		},
	},
}

return unitLights
