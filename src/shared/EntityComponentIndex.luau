--!strict

const EntityComponentIndex = {}
EntityComponentIndex.__index = EntityComponentIndex

type Definition = { read Name: string }

type ComponentMembers = {
	entityCount: number,
	instancesById: { [number]: number },
}

type IndexStorage = {
	_byDefinition: { [Definition]: ComponentMembers },
}

export type Index = typeof(setmetatable({} :: IndexStorage, EntityComponentIndex))

function EntityComponentIndex.new(): Index
	const data: IndexStorage = { _byDefinition = {} }
	return setmetatable(data, EntityComponentIndex)
end

function EntityComponentIndex.Add(self: Index, entityId: number, definition: Definition)
	local members = self._byDefinition[definition]
	if not members then
		members = { entityCount = 0, instancesById = {} }
		self._byDefinition[definition] = members
	end

	const count = members.instancesById[entityId] or 0
	if count == 0 then
		members.entityCount += 1
	end
	members.instancesById[entityId] = count + 1
end

const function removeMember(self: Index, definition: Definition, members: ComponentMembers, entityId: number)
	members.instancesById[entityId] = nil
	members.entityCount -= 1
	if members.entityCount == 0 then
		self._byDefinition[definition] = nil
	end
end

function EntityComponentIndex.Remove(self: Index, entityId: number, definition: Definition): boolean
	const members = self._byDefinition[definition]
	if not members then
		return false
	end

	const count = members.instancesById[entityId]
	if not count then
		return false
	end
	if count == 1 then
		removeMember(self, definition, members, entityId)
	else
		members.instancesById[entityId] = count - 1
	end
	return true
end

function EntityComponentIndex.RemoveEntity(self: Index, entityId: number)
	for definition, members in self._byDefinition do
		if members.instancesById[entityId] then
			removeMember(self, definition, members, entityId)
		end
	end
end

function EntityComponentIndex.Has(self: Index, entityId: number, definition: Definition): boolean
	const members = self._byDefinition[definition]
	return members ~= nil and members.instancesById[entityId] ~= nil
end

function EntityComponentIndex.GetCount(self: Index, definition: Definition): number
	const members = self._byDefinition[definition]
	return if members then members.entityCount else 0
end

function EntityComponentIndex.GetInstanceCount(self: Index, entityId: number, definition: Definition): number
	const members = self._byDefinition[definition]
	return if members then members.instancesById[entityId] or 0 else 0
end

const function empty(): number?
	return nil
end

function EntityComponentIndex.Query(self: Index, first: Definition, ...: Definition): () -> number?
	local smallest = self._byDefinition[first]
	if not smallest then
		return empty
	end

	const filters: { { [number]: number } } = {}
	for _, definition in { ... } do
		local members = self._byDefinition[definition]
		if not members then
			return empty
		end
		if members.entityCount < smallest.entityCount then
			members, smallest = smallest, members
		end
		table.insert(filters, members.instancesById)
	end

	const candidates = smallest.instancesById
	local cursor: number? = next(candidates)
	return function(): number?
		while true do
			const entityId = cursor
			if entityId == nil then
				return nil
			end
			cursor = next(candidates, entityId)
			local matches = true
			for _, instances in filters do
				if not instances[entityId] then
					matches = false
					break
				end
			end
			if matches then
				return entityId
			end
		end
	end
end

function EntityComponentIndex.Clear(self: Index)
	table.clear(self._byDefinition)
end

return EntityComponentIndex
