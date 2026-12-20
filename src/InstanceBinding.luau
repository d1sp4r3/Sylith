--!strict

const RunService = game:GetService("RunService")
const Signal = require(script.Parent.Parent.Signal)
const Reference = require(script.Parent.InstanceReference)

const InstanceBinding = {}
const isServer = RunService:IsServer()

export type Options = {
	read DestroyWithInstance: boolean?,
}

type Owner = {
	read Id: number,
	read World: unknown,
	read BindingChanged: Signal.Signal<>,
	read InstanceAdded: Signal.Signal<Instance>,
	read InstanceRemoved: Signal.Signal<Instance>,
	read _destroyed: boolean,
}

type Binding = {
	owner: Owner,
	instanceId: string,
	-- Direct bindings know the object before deferred ancestry signals run.
	direct: Instance?,
	current: Instance?,
	release: (() -> ())?,
	destroyWithInstance: boolean,
}

const bindings: { [Owner]: Binding } = {}
-- Reserve the ID even during stream-out. Instance keys exist only while
-- visible and allow hit detection without reading tags or attributes.
type Index = { [string | Instance]: Binding }
const worlds: { [unknown]: Index } = {}

const function change(binding: Binding, instance: Instance?)
	const owner = binding.owner
	if bindings[owner] ~= binding or binding.current == instance then
		return
	end
	const index = worlds[owner.World]
	const previous = binding.current
	binding.current = nil
	if previous then
		if not binding.direct then
			index[previous] = nil
		end
		owner.InstanceRemoved:Fire(previous)
	end
	-- A listener can rebind or destroy the entity synchronously.
	if instance and bindings[owner] == binding and binding.current == nil then
		if index[instance] and index[instance] ~= binding then
			return
		end
		index[instance] = binding
		binding.current = instance
		owner.InstanceAdded:Fire(instance)
	end
end

function InstanceBinding.GetEntityId(world: unknown, instance: Instance): number?
	const index = worlds[world]
	const binding = index and index[instance]
	if binding and instance:IsDescendantOf(game) then
		return binding.owner.Id
	end
	return nil
end

function InstanceBinding.GetInstance(owner: Owner): Instance?
	const binding = bindings[owner]
	const instance = binding and (binding.direct or binding.current)
	return if instance and instance:IsDescendantOf(game) then instance else nil
end

function InstanceBinding.GetInstanceId(owner: Owner): string?
	const binding = bindings[owner]
	return if binding then binding.instanceId else nil
end

function InstanceBinding.UnbindInstance(owner: Owner): boolean
	const binding = bindings[owner]
	if not binding then
		return false
	end
	bindings[owner] = nil
	const index = worlds[owner.World]
	index[binding.instanceId] = nil
	const indexed = binding.direct or binding.current
	if indexed then
		index[indexed] = nil
	end
	if not next(index) then
		worlds[owner.World] = nil
	end
	if binding.release then
		binding.release()
	end
	owner.BindingChanged:Fire()
	if binding.current then
		owner.InstanceRemoved:Fire(binding.current)
	end
	return true
end

const function reserve(owner: Owner, instanceId: string): Binding
	assert(not owner._destroyed, "Entity is destroyed")
	const index = worlds[owner.World]
	assert(not index or not index[instanceId], "Instance already bound in this world")
	InstanceBinding.UnbindInstance(owner)
	assert(not owner._destroyed and not bindings[owner], "Binding changed during removal")
	const entries: Index = worlds[owner.World] or {}
	assert(not entries[instanceId], "Instance was claimed during removal")
	const binding: Binding = {
		owner = owner,
		instanceId = instanceId,
		direct = nil,
		current = nil,
		release = nil,
		destroyWithInstance = false,
	}
	bindings[owner] = binding
	entries[instanceId] = binding
	worlds[owner.World] = entries
	return binding
end

function InstanceBinding.BindToInstanceId(owner: Owner, instanceId: string): string
	assert(not isServer, "BindToInstanceId is client-only")
	assert(typeof(instanceId) == "string" and instanceId ~= "", "Expected a non-empty instance ID")
	if InstanceBinding.GetInstanceId(owner) == instanceId then
		return instanceId
	end
	const visible = Reference.Get(instanceId)
	const index = worlds[owner.World]
	if visible and index and index[visible] then
		assert(index[visible].owner == owner, "Instance already bound in this world")
	end
	const binding = reserve(owner, instanceId)
	binding.release = Reference.Observe(instanceId, function(instance)
		change(binding, instance)
	end)
	owner.BindingChanged:Fire()
	change(binding, Reference.Get(instanceId))
	return instanceId
end

function InstanceBinding.Bind(owner: Owner, instance: Instance, options: Options?, destroy: () -> ()): string
	assert(not owner._destroyed, "Entity is destroyed")
	assert(typeof(instance) == "Instance", "Expected an Instance")
	const destroyWithInstance = options ~= nil and options.DestroyWithInstance == true
	assert(isServer or not destroyWithInstance, "DestroyWithInstance is server-only")
	const instanceId, remote = Reference.GetId(instance)
	const existing = bindings[owner]
	const index = worlds[owner.World]
	assert(not index or not index[instance] or index[instance] == existing, "Instance already bound in this world")
	if existing and existing.instanceId == instanceId then
		existing.destroyWithInstance = destroyWithInstance
		return existing.instanceId
	end
	if remote and instanceId then
		return InstanceBinding.BindToInstanceId(owner, instanceId)
	end

	const acquired = Reference.Acquire(instance)
	const succeeded, result = pcall(reserve, owner, acquired)
	if not succeeded then
		Reference.Release(instance)
		error(result, 0)
	end
	const binding = result :: Binding
	binding.direct = instance
	worlds[owner.World][instance] = binding
	binding.destroyWithInstance = destroyWithInstance
	const function refresh()
		change(binding, if instance:IsDescendantOf(game) then instance else nil)
	end
	const ancestry = instance.AncestryChanged:Connect(refresh)
	const destroying = instance.Destroying:Connect(function()
		if bindings[owner] ~= binding then
			return
		end
		if binding.destroyWithInstance then
			destroy()
		else
			InstanceBinding.UnbindInstance(owner)
		end
	end)
	binding.release = function()
		ancestry:Disconnect()
		destroying:Disconnect()
		Reference.Release(instance)
	end
	owner.BindingChanged:Fire()
	refresh()
	return acquired
end

return table.freeze(InstanceBinding)
