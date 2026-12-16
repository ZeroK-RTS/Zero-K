-- $Id: general.lua 3171 2008-11-06 09:06:29Z det $
---------------------------------------------------------------------------------------------
---------------------------------------------------------------------------------------------
--
--  file:    general.h.lua
--  brief:   collection of some usefull functions used in LUPS
--  authors: jK
--  last updated: 30 Oct. 2007
--
--  Copyright (C) 2007.
--  Licensed under the terms of the GNU GPL, v2 or later.
--
---------------------------------------------------------------------------------------------
---------------------------------------------------------------------------------------------

local floor = math.floor
function MixColors(col1, col2, frac)
	local oFrac = 1-frac
	return {col1[1]*oFrac + col2[1]*frac, col1[2]*oFrac + col2[2]*frac, col1[3]*oFrac + col2[3]*frac, col1[4]*oFrac + col2[4]*frac}
end

function GetColor(colormap,life)
	local ncolors = #colormap
	if (life>=1)or(ncolors==1) then
		local col = colormap[ncolors]
		return col[1],col[2],col[3],col[4]
	end
	local posn  = 1 + (ncolors-1) * life
	local iposn = floor(posn)
	local aa = posn - iposn
	local ia = 1-aa

	local col1,col2 = colormap[iposn],colormap[iposn+1]

	return col1[1]*ia + col2[1]*aa, col1[2]*ia + col2[2]*aa,
				 col1[3]*ia + col2[3]*aa, col1[4]*ia + col2[4]*aa
end

function InitShieldColors(self)
	-- Always give this effect its own draw colors, even if options supplied them.
	self.shieldColor1 = {0, 0, 0, 0}
	self.shieldColor2 = {0, 0, 0, 0}
end

local function MergeShieldColor(col, frac, out)
	local a, b = col[1], col[2]
	local inv = 1 - frac
	out[1] = frac*a[1] + inv*b[1]
	out[2] = frac*a[2] + inv*b[2]
	out[3] = frac*a[3] + inv*b[3]
	out[4] = frac*a[4] + inv*b[4]
	return out
end

-- Shield spheres are drawn in unit space: a unit sphere scaled by size * (1 + sizeDrift),
-- moved by pos. Uses the active camera, so it is also right in the water passes.
function IsShieldSphereInView(self)
	local x, y, z = Spring.GetUnitViewPosition(self.unit)
	if not x then
		return true
	end
	local pos = self.pos
	-- NB: `pos` is in unit space so would need to take rotations
	-- into account to be correct in the world space. Extending the
	-- sphere is cheaper
	local radius = self.size * (1 + (self.sizeDrift or 0)) + math.diag(pos[1], pos[2], pos[3])
	return Spring.IsSphereInView(x, y, z, radius)
end

local hitOpacityMult = {0.2, 0.5, 0.5}
local HIT_DURATION = 2
function GetShieldColor(unitID, self)
	local _, charge = Spring.GetUnitShieldState(unitID)
	local frac = math.max(0, math.min(1, charge/((self.shieldCapacity or 10000) * (Spring.GetUnitRulesParam(unitID, "totalShieldMaxMult") or 1))))
	-- Refill both colors on each pass, including alpha modified by the last draw.
	local col1 = MergeShieldColor(self.colormap1, frac, self.shieldColor1)
	local col2 = self.colormap2 and MergeShieldColor(self.colormap2, frac, self.shieldColor2)
	
	local boundCharge = math.max(20, charge)
	local changeAlphaMult = 0.1 + 0.9*boundCharge/(boundCharge + 100)
	col1[4] = col1[4]*changeAlphaMult
	if col2 then
		col2[4] = col2[4]*changeAlphaMult
	end
	
	if self.hitResposeMult ~= 0 then
		local hitTime = Spring.GetUnitRulesParam(unitID, "shieldHitFrame")
		local frame = Spring.GetGameFrame()
		if hitTime and (hitTime + HIT_DURATION > frame) then
			col1[4] = col1[4] + (col1[4] or 0.5)*(hitOpacityMult[frame - hitTime + 1] or 1)*(self.hitResposeMult or 1)
			if col2 then
				col2[4] = col2[4] + (col2[4] or 0.5)*(hitOpacityMult[frame - hitTime + 1] or 1)*(self.hitResposeMult or 1)
			end
		end
	end
	
	return col1, col2
end

local type  = type
local pairs = pairs
function CopyTable(outtable,intable)
	for i,v in pairs(intable) do
		if (type(v)=='table') then
			if (type(outtable[i])~='table') then outtable[i] = {} end
			CopyTable(outtable[i],v)
		else
			outtable[i] = v
		end
	end
end
local CopyTable = CopyTable

function MergeTable(table1,table2)
	local ret = {}
	CopyTable(ret,table2)
	CopyTable(ret,table1)
	return ret
end

function CreateSubTables(startTable,SubIndexes)
	for i=1,#SubIndexes do
		local v = SubIndexes[i]
		if (startTable[v] == nil) then startTable[v] = {} end
		startTable = startTable[v]
	end
	return startTable
end

function BlendColor(c1,c2,mix)
	if (mix>1) then mix=1 end
	local mixInv = 1-mix
	return {
		c1[1]*mixInv + c2[1]*mix,
		c1[2]*mixInv + c2[2]*mix,
		c1[3]*mixInv + c2[3]*mix,
		(c1[4] or 1)*mixInv + (c2[4] or 1)*mix
	}
end

function Blend(a,b,mix)
	if (mix>1) then mix=1 end
	return a*(1-mix) + b*mix
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
