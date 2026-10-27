--!strict
--[[
	ParticleBurst

	One-shot bursts from an Attachment of ParticleEmitters (the
	ReplicatedStorage.Shared.Assets.VFX templates), by the convention those are
	authored to: every emitter fires its EmitCount attribute (DEFAULT_EMIT_COUNT
	without one) after its EmitDelay attribute (seconds, 0 without one).

	Spawn hangs a clone on its own invisible marker part (PartUtils), so nothing
	else owns it - it can't be swapped or destroyed under the burst the way a
	model's part can - and throws both away once the last particle is gone. Its
	emitters are switched off first: a template left Enabled so it previews in
	Studio would otherwise keep streaming particles until the clone goes.
]]

--//Services
local ReplicatedStorage = game:GetService("ReplicatedStorage")

--//Packages
local InstanceUtils = require(script.Parent.InstanceUtils)
local PartUtils = require(script.Parent.PartUtils)

local DEFAULT_EMIT_COUNT = 10 -- for an emitter with no EmitCount attribute
local REMOVE_SLACK = 0.1 -- extra seconds after the last particle can have died before the clone goes

local ParticleBurst = {}

function ParticleBurst.EmitCountOf(emitter: ParticleEmitter): number
	local count = emitter:GetAttribute("EmitCount")
	return if typeof(count) == "number" then count else DEFAULT_EMIT_COUNT
end

function ParticleBurst.EmitDelayOf(emitter: ParticleEmitter): number
	local delay = emitter:GetAttribute("EmitDelay")
	return if typeof(delay) == "number" then math.max(delay, 0) else 0
end

-- Seconds from a burst until every emitter under `root` has had its last particle die.
function ParticleBurst.Lifetime(root: Instance): number
	local longest = 0
	for _, emitter in root:GetDescendants() do
		if emitter:IsA("ParticleEmitter") then
			longest = math.max(longest, ParticleBurst.EmitDelayOf(emitter) + emitter.Lifetime.Max)
		end
	end
	return longest
end

-- Fires `count` particles once the emitter's EmitDelay is up (straight away without one).
function ParticleBurst.Emit(emitter: ParticleEmitter, count: number)
	local delay = ParticleBurst.EmitDelayOf(emitter)
	if delay <= 0 then
		emitter:Emit(count)
		return
	end
	task.delay(delay, function()
		if emitter.Parent then
			emitter:Emit(count)
		end
	end)
end

-- Every particle's size times `factor`, for one template played at different sizes.
function ParticleBurst.ScaleSize(root: Instance, factor: number)
	for _, emitter in root:GetDescendants() do
		if emitter:IsA("ParticleEmitter") then
			local keypoints = {}
			for _, keypoint in emitter.Size.Keypoints do
				table.insert(keypoints, NumberSequenceKeypoint.new(keypoint.Time, keypoint.Value * factor, keypoint.Envelope * factor))
			end
			emitter.Size = NumberSequence.new(keypoints)
		end
	end
end

-- A clone of `template` at `cframe` on a marker part named `hostName`, both gone
-- `lifetime` seconds from now. Nothing is emitted yet.
function ParticleBurst.Spawn(template: Attachment, cframe: CFrame, hostName: string, lifetime: number): Attachment
	local host = PartUtils.createInvisiblePart()
	host.Name = hostName
	host.Size = Vector3.one
	host.Position = cframe.Position

	local vfx = template:Clone()
	for _, emitter in vfx:GetDescendants() do
		if emitter:IsA("ParticleEmitter") then
			emitter.Enabled = false
		end
	end
	vfx.Parent = host
	vfx.WorldCFrame = cframe

	task.delay(lifetime + REMOVE_SLACK, function()
		host:Destroy() -- takes the attachment with it
	end)
	return vfx
end

-- Spawn, then fire every emitter its own EmitCount - its particles `sizeScale`
-- times the template's size, when given.
function ParticleBurst.Play(template: Attachment, cframe: CFrame, hostName: string, lifetime: number, sizeScale: number?): Attachment
	local vfx = ParticleBurst.Spawn(template, cframe, hostName, lifetime)
	if sizeScale then
		ParticleBurst.ScaleSize(vfx, sizeScale)
	end
	for _, emitter in vfx:GetDescendants() do
		if emitter:IsA("ParticleEmitter") then
			ParticleBurst.Emit(emitter, ParticleBurst.EmitCountOf(emitter))
		end
	end
	return vfx
end

-- A player for the ReplicatedStorage.Shared.Assets.VFX[assetName] Attachment
-- that bursts it at the centre of a model, its particles sizePerStud x the
-- template's size for every stud of the model's largest side. The template is
-- waited for in the background, so this never yields; until it's in, playing
-- does nothing.
function ParticleBurst.ModelBurst(assetName: string): (model: Model, sizePerStud: number) -> ()
	local template: Attachment? = nil
	local lifetime = 0
	task.spawn(function()
		local found = InstanceUtils.AwaitPath(ReplicatedStorage, { "Shared", "Assets", "VFX", assetName }, assetName)
		if not found:IsA("Attachment") then
			warn(`ParticleBurst: {found:GetFullName()} is a {found.ClassName}, not an Attachment - it won't play`)
			return
		end
		lifetime = ParticleBurst.Lifetime(found)
		template = found
	end)

	return function(model: Model, sizePerStud: number)
		if not template then
			return
		end
		local boxCFrame, boxSize = model:GetBoundingBox()
		local sizeScale = sizePerStud * math.max(boxSize.X, boxSize.Y, boxSize.Z)
		ParticleBurst.Play(template, CFrame.new(boxCFrame.Position), assetName, lifetime, sizeScale)
	end
end

return ParticleBurst
