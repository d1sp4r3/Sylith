--!strict

const InstanceBinding = require(script.Parent.InstanceBinding)
const EntityComponentIndex = require(script.Parent.EntityComponentIndex)
const Signal = require(script.Parent.Parent.Signal)
-- GoodSignal 0.3.1 omits DisconnectAll from its exported Signal type.
const disconnectAll = (Signal.DisconnectAll :: unknown) :: <T...>(Signal.Signal<T...>) -> ()

const World = {}
World.__index = World

type ComponentDefinition = { read Name: string }

export type Callbacks = {
	read Detach: (entity: { read Id: number }) -> (),
	read ComponentAdded: (entityId: number, definition: ComponentDefinition, key: string) -> (),
	read ComponentRemoved: (entityId: number, definition: ComponentDefinition, key: string) -> (),
}

type WorldData<TEntity> = {
	_callbacks: Callbacks,
	_componentIndex: EntityComponentIndex.Index,
	_entities: { [number]: TEntity },
	_nextId: number,
	_idStep: number,
	_creating: { [number]: boolean },
	_removing: { [number]: boolean },
	_destroyed: boolean,

	-- Listeners receive the ID. GetEntity(id) works until EntityRemoved.
	EntityAdded: Signal.Signal<number>,
	EntityRemoving: Signal.Signal<number>,
	EntityRemoved: Signal.Signal<number>,
	Destroying: Signal.Signal<>,
	Destroyed: Signal.Signal<>,

	_createEntity: (number, World<TEntity>, Callbacks) -> TEntity,
	_destroyEntity: (TEntity) -> (),
}

export type World<TEntity> = typeof(setmetatable({} :: WorldData<TEntity>, World))

const function detachEntity<TEntity>(self: World<TEntity>, entityId: number, entity: TEntity): boolean
	if self._entities[entityId] ~= entity or self._removing[entityId] then
		return false
	end

	-- A Removing listener may try to destroy this same entity again.
	self._removing[entityId] = true
	self.EntityRemoving:Fire(entityId)
	self._entities[entityId] = nil
	self._componentIndex:RemoveEntity(entityId)
	self._removing[entityId] = nil
	self.EntityRemoved:Fire(entityId)
	return true
end

function World.new<TEntity>(
	createEntity: (number, World<TEntity>, Callbacks) -> TEntity,
	destroyEntity: (TEntity) -> (),
	localIds: "Negative"?
): World<TEntity>
	local world: World<TEntity>
	const index = EntityComponentIndex.new()

	const callbacks: Callbacks = {
		Detach = function(entity)
			const current = world:GetEntity(entity.Id)
			if current ~= nil and rawequal(current, entity) then
				detachEntity(world, entity.Id, current)
			end
		end,

		ComponentAdded = function(entityId, definition, _key)
			index:Add(entityId, definition)
		end,

		ComponentRemoved = function(entityId, definition, _key)
			index:Remove(entityId, definition)
		end,
	}

	const data: WorldData<TEntity> = {
		_callbacks = table.freeze(callbacks),
		_componentIndex = index,
		_entities = {},
		_nextId = 0,
		_idStep = if localIds == "Negative" then -1 else 1,
		_creating = {},
		_removing = {},
		_destroyed = false,

		EntityAdded = Signal.new(),
		EntityRemoving = Signal.new(),
		EntityRemoved = Signal.new(),
		Destroying = Signal.new(),
		Destroyed = Signal.new(),

		_createEntity = createEntity,
		_destroyEntity = destroyEntity,
	}

	world = setmetatable(data, World)
	return world
end

function World.GetEntity<TEntity>(self: World<TEntity>, entityId: number): TEntity?
	return self._entities[entityId]
end

function World.GetEntityByInstance<TEntity>(self: World<TEntity>, instance: Instance, includeAncestors: boolean?): TEntity?
	local current: Instance? = instance
	while current do
		const entityId = InstanceBinding.GetEntityId(self, current)
		if entityId then
			return self:GetEntity(entityId)
		end
		if not includeAncestors then
			break
		end
		current = current.Parent
	end
	return nil
end

const function insertEntity<TEntity>(self: World<TEntity>, entityId: number): TEntity
	assert(not self._destroyed, "World is destroyed")
	assert(
		self._entities[entityId] == nil and not self._removing[entityId] and not self._creating[entityId],
		`Entity #{entityId} already exists`
	)

	self._creating[entityId] = true
	const succeeded, result = pcall(self._createEntity, entityId, self, self._callbacks)
	self._creating[entityId] = nil
	if not succeeded or result == nil then
		self._componentIndex:RemoveEntity(entityId)
		error(if succeeded then "Entity constructor returned nil" else result, 0)
	end
	const entity = result :: TEntity
	if self._destroyed or self._entities[entityId] ~= nil then
		self._componentIndex:RemoveEntity(entityId)
		self._destroyEntity(entity)
		error(`World destroyed or Entity #{entityId} replaced during creation`)
	end
	self._entities[entityId] = entity
	self.EntityAdded:Fire(entityId)

	return entity
end

function World.CreateEntity<TEntity>(self: World<TEntity>): TEntity
	assert(not self._destroyed, "World is destroyed")
	-- Reserve before calling user code. A nested creation can already own the next ID.
	self._nextId += self._idStep
	return insertEntity(self, self._nextId)
end

-- Client-only entities use negative IDs in a mirrored world. Positive IDs
-- belong to the server and can arrive out of order or with gaps.
function World.ImportEntity<TEntity>(self: World<TEntity>, entityId: number): TEntity
	assert(self._idStep < 0 and entityId > 0 and entityId % 1 == 0, "Invalid remote entity ID")
	return insertEntity(self, entityId)
end

function World.GetEntities<TEntity>(self: World<TEntity>): { [number]: TEntity }
	return table.clone(self._entities)
end

function World.Query<TEntity>(self: World<TEntity>, first: ComponentDefinition, ...: ComponentDefinition)
	-- Snapshot membership so callers can add or destroy entities during iteration.
	const matches: { [number]: TEntity } = {}
	for entityId in self._componentIndex:Query(first, ...) do
		matches[entityId] = self._entities[entityId]
	end
	return pairs(matches)
end

function World.IsDestroyed<TEntity>(self: World<TEntity>): boolean
	return self._destroyed
end

function World.DestroyEntity<TEntity>(self: World<TEntity>, entityId: number): boolean
	const entity = self:GetEntity(entityId)
	if entity == nil or not detachEntity(self, entityId, entity) then
		return false
	end

	self._destroyEntity(entity)

	return true
end

function World.Destroy<TEntity>(self: World<TEntity>)
	if self._destroyed then
		return
	end
	self._destroyed = true
	self.Destroying:Fire()

	for entityId in self:GetEntities() do
		self:DestroyEntity(entityId)
	end
	self.Destroyed:Fire()
	disconnectAll(self.EntityAdded)
	disconnectAll(self.EntityRemoving)
	disconnectAll(self.EntityRemoved)
	disconnectAll(self.Destroying)
	disconnectAll(self.Destroyed)
end

return World
