--!strict
--[[
	SwingRelayController

	Tells the server about your pickaxe swings so everyone nearby sees your arm swing too,
	and plays other players' swings on this device. Port of the mining system's Network
	module over the project's Net RemoteEvents.

	Only the arm swing is relayed - an egg's health and its break are already shared
	through its replicated attributes (BreakEggsService). No sound either: PickaxeSounds plays everything as a non-positional local
	cue, which would make a swing 300 studs away as loud as your own. Your own swings
	never wait on this: PickaxeController plays them straight away.
]]

--//Services
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

--//Configs
local RemoteConfig = require(ReplicatedStorage.Shared.Configs.RemoteConfig)

--//Packages
local Net = require(ReplicatedStorage.Shared.Packages.Net)

--//Controllers
local PickaxeSwing = require(script.Parent.PickaxeSwing)

--//Cache
local swingEvent: RemoteEvent? = nil

local SwingRelayController = {}

local function OnOtherSwing(swingerUserId: any)
	if typeof(swingerUserId) ~= "number" then
		return
	end
	local swinger = Players:GetPlayerByUserId(swingerUserId)
	if not swinger or swinger == Players.LocalPlayer then
		return
	end
	-- their character might not be loaded here (far away, streaming): nothing to show then
	local character = swinger.Character
	if not character then
		return
	end
	PickaxeSwing.Play(character, false)
end

function SwingRelayController.SendSwing()
	if swingEvent then
		swingEvent:FireServer()
	end
end

function SwingRelayController.Start()
	swingEvent = Net:RemoteEvent(RemoteConfig.Pickaxe.Swing.Name)
	Net:Connect(RemoteConfig.Pickaxe.Swing.Name, OnOtherSwing)
end

return SwingRelayController
