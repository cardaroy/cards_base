ENT.Base = "base_ai"
ENT.Type = "ai"
ENT.PrintName = "CB Base NPC"
ENT.Author = "cards"
ENT.Category = "vj_cards_base"
ENT.Spawnable = false
ENT.AutomaticFrameAdvance = true
ENT.IsCBNPC = true

-- Player-anim remap (cb/sh_animsync.lua): the server's own sequence/gesture numbers and move
-- pose values, translated by name on each client. Units that add NetworkVars must call
-- BaseClass.SetupDataTables(self) and use slots above these.
function ENT:SetupDataTables()
	self:NetworkVar("Bool", 0, "CBRemap")
	self:NetworkVar("Int", 0, "CBSeq")
	self:NetworkVar("Int", 1, "CBGest")
	self:NetworkVar("Float", 0, "CBMoveX")
	self:NetworkVar("Float", 1, "CBMoveY")
	self:NetworkVar("String", 0, "CBWeapon") -- weapon id (cb/sh_weapons.lua), drawn by cl_init
end
