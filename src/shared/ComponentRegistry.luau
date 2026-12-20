--!strict

export type Definition = {
	read IsBound: true,
	read Replicated: boolean,
	read Name: string,
	read Requires: unknown,
	read Create: (never, ...never) -> unknown,
}

const definitions: { [string]: Definition } = {}
const ComponentRegistry = {}

function ComponentRegistry.Get(name: string): Definition?
	return definitions[name]
end

function ComponentRegistry.Has(name: string): boolean
	return definitions[name] ~= nil
end

function ComponentRegistry.GetAll(): { [string]: Definition }
	return table.clone(definitions)
end

function ComponentRegistry.Register(definition: Definition)
	assert(definition.IsBound == true and typeof(definition.Create) == "function", "Expected a bound component")
	const name = definition.Name
	assert(typeof(name) == "string" and name ~= "", "Expected a non-empty component name")
	const existing = definitions[name]
	assert(existing == nil or rawequal(existing, definition), `Duplicate component '{name}'`)
	definitions[name] = definition
end

return ComponentRegistry
