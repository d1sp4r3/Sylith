--!strict

-- A reference ID travels as a string. The actual Instance is resolved locally.
const CollectionService = game:GetService("CollectionService")
const HttpService = game:GetService("HttpService")
const RunService = game:GetService("RunService")

const TAG = "ECFBound"
const ATTRIBUTE = "ECFInstanceId"
const isServer = RunService:IsServer()
const InstanceReference = {}

type Source = {
	instanceId: string,
	users: number,
}
type Watch = {
	instanceId: string?,
	connection: RBXScriptConnection,
}
type Listener = (Instance?) -> ()

const sources: { [Instance]: Source } = {}
const byId: { [string]: Instance } = {}
const watches: { [Instance]: Watch } = {}
const candidates: { [string]: { [Instance]: boolean } } = {}
const listeners: { [string]: { [Listener]: boolean? } } = {}

-- A clone can briefly carry its original's tag and ID. Never guess which
-- object is the right one while the ID is ambiguous.
const function resolve(instanceId: string): Instance?
	const source = byId[instanceId]
	if source then
		return if source:IsDescendantOf(game) then source else nil
	end
	const group = candidates[instanceId]
	if group then
		const first = next(group)
		if first and next(group, first) == nil then
			return first
		end
	end
	return nil
end

const function notify(instanceId: string)
	const group = listeners[instanceId]
	if group then
		for listener in table.clone(group) do
			if group[listener] then
				listener(resolve(instanceId))
			end
		end
	end
end

const function refresh(instance: Instance, removed: boolean?)
	const watch = watches[instance]
	if not watch then
		return
	end
	const present = not removed and instance:IsDescendantOf(game) and CollectionService:HasTag(instance, TAG)
	const attribute = if present then instance:GetAttribute(ATTRIBUTE) else nil
	const instanceId = if typeof(attribute) == "string" and attribute ~= "" then attribute else nil
	const old = watch.instanceId
	if not present then
		watch.connection:Disconnect()
		watches[instance] = nil
	end
	if instanceId == old then
		return
	end
	watch.instanceId = instanceId
	if old then
		const group = candidates[old]
		group[instance] = nil
		if not next(group) then
			candidates[old] = nil
		end
	end
	if instanceId then
		const group = candidates[instanceId] or {}
		group[instance] = true
		candidates[instanceId] = group
	end
	if old then
		notify(old)
	end
	if instanceId then
		notify(instanceId)
	end
end

const function watchInstance(instance: Instance)
	if not watches[instance] then
		watches[instance] = {
			instanceId = nil,
			connection = instance:GetAttributeChangedSignal(ATTRIBUTE):Connect(function()
				refresh(instance)
			end),
		}
	end
	refresh(instance)
end

if not isServer then
	-- Subscribe before scanning. Attribute and tag replication can arrive in either order.
	CollectionService:GetInstanceAddedSignal(TAG):Connect(watchInstance)
	-- An immediate removal signal can precede the change to Parent.
	CollectionService:GetInstanceRemovedSignal(TAG):Connect(function(instance)
		refresh(instance, true)
	end)
	for _, instance in CollectionService:GetTagged(TAG) do
		watchInstance(instance)
	end
end

function InstanceReference.Observe(instanceId: string, listener: Listener): () -> ()
	assert(not isServer, "Only clients resolve replicated instance IDs")
	const group: { [Listener]: boolean? } = listeners[instanceId] or {}
	group[listener] = true
	listeners[instanceId] = group
	return function()
		group[listener] = nil
		if not next(group) and listeners[instanceId] == group then
			listeners[instanceId] = nil
		end
	end
end

function InstanceReference.Get(instanceId: string): Instance?
	return resolve(instanceId)
end

-- The second return value distinguishes remote metadata from a local source.
function InstanceReference.GetId(instance: Instance): (string?, boolean)
	const source = sources[instance]
	if source then
		return source.instanceId, false
	end
	if not isServer and CollectionService:HasTag(instance, TAG) then
		const instanceId = instance:GetAttribute(ATTRIBUTE)
		if typeof(instanceId) == "string" and instanceId ~= "" then
			return instanceId, true
		end
	end
	return nil, false
end

-- Several worlds can independently reference the same object. Only the
-- last release removes the metadata. Local client objects stay local.
function InstanceReference.Acquire(instance: Instance): string
	const existing = sources[instance]
	if existing then
		existing.users += 1
		return existing.instanceId
	end
	const instanceId = HttpService:GenerateGUID(false)
	byId[instanceId] = instance
	sources[instance] = { instanceId = instanceId, users = 1 }
	if isServer then
		instance:SetAttribute(ATTRIBUTE, instanceId)
		CollectionService:AddTag(instance, TAG)
	end
	return instanceId
end

function InstanceReference.Release(instance: Instance)
	const source = sources[instance]
	assert(source, "Release requires an acquired Instance")
	source.users -= 1
	if source.users > 0 then
		return
	end
	byId[source.instanceId] = nil
	sources[instance] = nil
	if isServer and instance:GetAttribute(ATTRIBUTE) == source.instanceId then
		instance:SetAttribute(ATTRIBUTE, nil)
		if not sources[instance] then
			CollectionService:RemoveTag(instance, TAG)
		end
	end
end

return table.freeze(InstanceReference)
