--!strict

const ReplicatedStorage = game:GetService("ReplicatedStorage")
const CollectionService = game:GetService("CollectionService")
const RunService = game:GetService("RunService")
const HttpService = game:GetService("HttpService")
const ECF = ReplicatedStorage.Packages.Sylith
const World = require(ECF.World)
const Entity = require(ECF.Entity)
const Component = require(ECF.Component)

const function model(): Model
	const item = Instance.new("Model")
	item.Parent = workspace
	return item
end

const function testDirect()
	const world = World.new(Entity.new, Entity.Destroy)
	const other = World.new(Entity.new, Entity.Destroy)
	const firstEntity = world:CreateEntity()
	const secondEntity = world:CreateEntity()
	const mirror = other:CreateEntity()
	const first = model()
	const second = model()
	const part = Instance.new("Part")
	part.Anchored = true
	part.Parent = first
	const log: { string } = {}
	firstEntity.InstanceAdded:Connect(function(instance)
		assert(world:GetEntityByInstance(instance) == firstEntity, "Missing reverse mapping")
		table.insert(log, "+")
	end)
	firstEntity.InstanceRemoved:Connect(function(instance)
		assert(world:GetEntityByInstance(instance) == nil, "Stale reverse mapping")
		table.insert(log, "-")
	end)
	assert(firstEntity:GetInstance() == nil and firstEntity:GetInstanceId() == nil, "Unexpected initial binding")
	const instanceId: string = firstEntity:BindToInstance(first)
	assert(firstEntity:BindToInstance(first) == instanceId, "Repeated binding changed ID")
	assert(world:GetEntityByInstance(part) == nil, "Exact lookup should not walk ancestors")
	assert(world:GetEntityByInstance(part, true) == firstEntity, "Missing ancestor")
	secondEntity:BindToInstance(part)
	assert(world:GetEntityByInstance(part, true) == secondEntity, "Nearest binding must win")
	secondEntity:UnbindInstance()
	assert(mirror:BindToInstance(first) == instanceId, "Different IDs for the same object")
	assert(other:GetEntityByInstance(first) == mirror, "World isolation failed")
	secondEntity:BindToInstance(second)
	assert(not pcall(function()
		firstEntity:BindToInstance(second)
	end), "Duplicate binding accepted")
	assert(firstEntity:GetInstance() == first and secondEntity:GetInstance() == second, "Failed bind changed state")
	assert(secondEntity:UnbindInstance() and not secondEntity:UnbindInstance(), "Unbind should be idempotent")
	firstEntity:BindToInstance(second)
	assert(world:GetEntityByInstance(first) == nil, "Rebind left an old mapping")
	assert(other:GetEntityByInstance(first) == mirror, "Rebind changed another world")
	second.Parent = nil
	task.wait()
	assert(firstEntity:GetInstance() == nil and not firstEntity:IsDestroyed(), "Temporary absence destroyed entity")
	second.Parent = workspace
	task.wait()
	assert(firstEntity:GetInstance() == second, "Object did not return")
	firstEntity:Destroy()
	assert(table.concat(log) == "+-+-+-", "Unexpected binding event order")
	assert(second.Parent == workspace and world:GetEntityByInstance(second) == nil, "Unexpected ownership")
	world:Destroy()
	other:Destroy()
	assert(not CollectionService:HasTag(first, "ECFBound"), "Tag leaked")
	assert(first:GetAttribute("ECFInstanceId") == nil, "ID leaked")
	first:Destroy()
	second:Destroy()
end

const function testServer()
	const world = World.new(Entity.new, Entity.Destroy)
	const owner = world:CreateEntity()
	const first = Instance.new("Model")
	const instanceId = owner:BindToInstance(first)
	assert(owner:GetInstance() == nil, "Unparented instance is not visible")
	first.Parent = workspace
	assert(owner:GetInstance() == first and world:GetEntityByInstance(first) == owner, "Deferred ancestry race")
	first.Parent = nil
	assert(not owner:GetInstance() and not world:GetEntityByInstance(first), "Stale immediate lookup")
	first.Parent = workspace
	assert(
		first:GetAttribute("ECFInstanceId") == instanceId and CollectionService:HasTag(first, "ECFBound"),
		"Missing metadata"
	)
	first:Destroy()
	task.wait()
	assert(not owner:IsDestroyed() and owner:GetInstanceId() == nil, "Default destruction policy")
	const second = model()
	owner:BindToInstance(second, { DestroyWithInstance = true })
	second:Destroy()
	task.wait()
	assert(owner:IsDestroyed() and not world:GetEntity(owner.Id), "Opt-in destruction failed")
	world:Destroy()
end

const function testStreaming()
	const world = World.new(Entity.new, Entity.Destroy)
	const entity = world:CreateEntity()
	const marker = Entity.Bind(Component.Define({ Name = "Marker" }))
	const original = entity:AddComponent(marker)
	const instanceId = HttpService:GenerateGUID(false)
	entity:BindToInstanceId(instanceId)
	assert(entity:GetInstance() == nil, "Should wait for model")
	const first = model()
	CollectionService:AddTag(first, "ECFBound")
	task.wait()
	first:SetAttribute("ECFInstanceId", instanceId)
	task.wait()
	assert(entity:GetInstance() == first, "Late attribute ignored")
	first:SetAttribute("ECFInstanceId", HttpService:GenerateGUID(false))
	task.wait()
	assert(not entity:GetInstance() and not world:GetEntityByInstance(first), "Stale attribute mapping")
	first:SetAttribute("ECFInstanceId", instanceId)
	task.wait()
	assert(entity:GetInstance() == first, "Attribute restoration failed")
	first.Parent = nil
	task.wait()
	assert(entity:GetInstance() == nil and entity:GetInstanceId() == instanceId, "Lost binding on stream out")
	assert(world:GetEntityByInstance(first) == nil, "Stale lookup after stream out")
	const replacement = model()
	replacement:SetAttribute("ECFInstanceId", instanceId)
	CollectionService:AddTag(replacement, "ECFBound")
	task.wait()
	assert(entity:GetInstance() == replacement, "Replacement did not resolve")
	assert(entity:GetComponent(marker) == original, "Component was recreated")
	assert(world:GetEntityByInstance(replacement) == entity, "Missing reverse mapping after stream in")
	CollectionService:RemoveTag(replacement, "ECFBound")
	task.wait()
	assert(entity:GetInstance() == nil, "Removed tag kept a stale reference")
	CollectionService:AddTag(replacement, "ECFBound")
	task.wait()
	assert(entity:GetInstance() == replacement, "Restored tag did not resolve")
	entity:UnbindInstance()
	const late = world:CreateEntity()
	late:BindToInstanceId(instanceId)
	assert(late:GetInstance() == replacement, "Existing model ignored")
	first.Parent = workspace
	task.wait()
	assert(not late:GetInstance(), "Duplicate ID resolved ambiguously")
	first:Destroy()
	task.wait()
	assert(late:GetInstance() == replacement, "Duplicate ID did not recover")
	assert(not pcall(function()
		entity:BindToInstanceId(instanceId)
	end), "Duplicate stream binding accepted")
	late:Destroy()
	replacement.Parent = nil
	task.wait()
	replacement.Parent = workspace
	task.wait()
	assert(not world:GetEntityByInstance(replacement), "Destroyed entity reappeared")
	world:Destroy()
	replacement:Destroy()
end

return function()
	testDirect()
	if RunService:IsServer() then
		testServer()
	else
		testStreaming()
	end
end
