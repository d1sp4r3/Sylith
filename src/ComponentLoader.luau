--!strict

const Registry = require(script.Parent.ComponentRegistry)
const ComponentLoader = {}
const requireModule: (ModuleScript) -> unknown = require

const function loadDefinition(module: ModuleScript): Registry.Definition
	const value = requireModule(module)
	assert(typeof(value) == "table", `{module:GetFullName()} must return a component`)
	const fields = value :: { [string]: unknown }
	assert(
		fields.IsBound == true and typeof(fields.Create) == "function",
		`{module:GetFullName()} must return a bound component`
	)
	assert(
		typeof(fields.Name) == "string" and fields.Name ~= "",
		`{module:GetFullName()} must provide a component name`
	)
	return value :: Registry.Definition
end

function ComponentLoader.Load(...: Instance)
	const modules: { ModuleScript } = {}
	const seen: { [ModuleScript]: boolean } = {}
	const function include(module: ModuleScript)
		if not seen[module] then
			seen[module] = true
			table.insert(modules, module)
		end
	end
	for _, root in { ... } do
		if root:IsA("ModuleScript") then
			include(root)
		end
		for _, child in root:GetDescendants() do
			if child:IsA("ModuleScript") and child.Name:match("Component$") then
				include(child)
			end
		end
	end
	table.sort(modules, function(firstModule: ModuleScript, secondModule: ModuleScript)
		return firstModule:GetFullName() < secondModule:GetFullName()
	end)

	-- Require can yield. Validate the entire batch before publishing anything.
	const pending: { [string]: Registry.Definition } = {}
	for _, module in modules do
		const definition = loadDefinition(module)
		const name = definition.Name
		const previous = pending[name]
		assert(
			previous == nil or rawequal(previous, definition),
			`Duplicate component '{name}' at {module:GetFullName()}`
		)
		pending[name] = definition
	end
	for name, definition in pending do
		const existing = Registry.Get(name)
		assert(existing == nil or rawequal(existing, definition), `Duplicate component '{name}'`)
	end
	for name, definition in pending do
		if not Registry.Has(name) then
			Registry.Register(definition)
		end
	end
end

return ComponentLoader
