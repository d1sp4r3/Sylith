--!strict

const StateStore = require(script.Parent.StateStore)
const Component = {}

type function StateOf(data: type)
	assert(data:is("table"), "CreateState must return a record")
	const disconnect = types.newfunction({ head = {} }, { head = {} })
	const changed = types.singleton("Changed")
	const building = {}
	const function fields(record: type, writable: boolean): type
		const children = types.newtable()
		if building[record] then
			return children
		end
		building[record] = true
		for key, field in record:properties() do
			const value = field.read
			if not value then
				continue
			end
			assert(not value:is("function"), "Functions cannot be stored in State")
			-- The first argument of __call is the field itself.
			const arguments = { types.unknown }
			local accessor = types.newfunction({ head = arguments }, { head = { value } })
			if writable and field.write then
				const transform = types.newfunction({ head = { value } }, { head = { field.write } })
				accessor = types.newfunction(
					{ head = arguments, tail = types.unionof(field.write, transform) },
					{ head = { value } }
				)
			end
			const nested: type = if value:is("table")
				then fields(value, writable and field.write ~= nil)
				else types.newtable()
			assert(not nested:readproperty(changed), "Changed is reserved on state fields")
			const callback = types.newfunction({ head = { value, value } }, { head = {} })
			nested:setreadproperty(changed, types.newfunction({ head = { callback } }, { head = { disconnect } }))
			const metatableType = types.newtable()
			metatableType:setreadproperty(types.singleton("__call"), accessor)
			nested:setmetatable(metatableType)
			children:setreadproperty(key, nested)
		end
		building[record] = nil
		return children
	end

	return fields(data, true)
end

export type State<T> = StateOf<T>

type function ConfigTable(configuration: type)
	if configuration:is("table") then
		const flag = configuration:readproperty(types.singleton("Replicated"))
		assert(not flag or flag:issubtypeof(types.boolean), "Replicated must be a boolean")
		return configuration
	end
	assert(configuration:is("intersection"), "Config must be a table")
	const result = types.newtable()
	local hasSide = false
	for _, part in configuration:components() do
		assert(part:is("table"), "Expected component configuration fields")
		for key, field in part:properties() do
			assert(not result:readproperty(key), "Duplicate configuration field")
			if key:value() == "Server" or key:value() == "Client" then
				assert(not hasSide, "Specialize a shared configuration without Server or Client")
				hasSide = true
				assert(field.read and field.read:is("table"), "Expected a table of methods")
			end
			if field.read then
				result:setreadproperty(key, field.read)
			end
			if field.write then
				result:setwriteproperty(key, field.write)
			end
		end
	end
	return result
end

type function Props(input: type)
	const configuration = ConfigTable(input)
	const create = configuration:readproperty(types.singleton("CreateState"))
	if not create then
		return types.singleton(nil)
	end
	assert(create:is("function"), "CreateState must be a function")
	const parameters = create:parameters()
	assert((not parameters.head or not parameters.head[2]), "CreateState accepts only props")
	return (parameters.head and parameters.head[1]) or types.singleton(nil)
end

-- References share the owner's Entity and World. Expanding those recursive
-- types again in every slot exceeds Luau's complexity limit. Project the
-- component fields and rebind method receivers to the smaller view.
type function DependencyView(instance: type)
	const view = types.newtable()
	for propertyName, property in instance:properties() do
		const value = property.read
		const side = propertyName:value()
		if not value or side == "World" or side == "Entity" then
			continue
		end
		if side ~= "Server" and side ~= "Shared" and side ~= "Client" then
			view:setreadproperty(propertyName, value)
			continue
		end
		const implementation = types.newtable()
		implementation:setreadproperty(types.singleton("State"), instance:readproperty(types.singleton("State")))
		implementation:setreadproperty(types.singleton("Root"), view)
		const metatableType = value:metatable()
		const methods = metatableType and metatableType:readproperty(types.singleton("__index"))
		if methods and methods:is("table") then
			for methodKey, method in methods:properties() do
				const methodType = method.read
				if methodType and methodType:is("function") then
					const parameters = methodType:parameters()
					const arguments = parameters.head
					const receiver = arguments and arguments[1]
					if
						arguments
						and receiver
						and receiver:is("table")
						and receiver:readproperty(types.singleton("State"))
					then
						arguments[1] = implementation
						implementation:setreadproperty(
							methodKey,
							types.newfunction(parameters, methodType:returns(), methodType:generics())
						)
					else
						implementation:setreadproperty(methodKey, methodType)
					end
				elseif methodType then
					implementation:setreadproperty(methodKey, methodType)
				end
			end
		end
		view:setreadproperty(propertyName, implementation)
	end
	return view
end

-- Options may override individual slots. Instances always have every slot resolved.
type function Dependencies(configuration: type, partial: type)
	const result = types.newtable()
	const requires = configuration:readproperty(types.singleton("Requires"))
	if not requires then
		return result
	end
	assert(requires:is("table"), "Requires must map named slots to bound components")
	for key, field in requires:properties() do
		const definition = field.read
		assert(definition and definition:is("table"), "Expected a bound component")
		const create = definition:readproperty(types.singleton("Create"))
		assert(create and create:is("function"), "Expected a component factory")
		const head = create:returns().head
		local instance = head and head[1]
		assert(instance, "Missing component instance type")
		if instance:is("intersection") then
			for _, part in instance:components() do
				if part:is("table") and part:readproperty(types.singleton("Key")) then
					instance = part
					break
				end
			end
		end
		assert(instance:is("table"), "Expected Entity.Bind")
		if partial:value() then
			const reference = types.newtable()
			reference:setreadproperty(types.singleton("Key"), types.string)
			reference:setreadproperty(types.singleton("State"), instance:readproperty(types.singleton("State")))
			result:setreadproperty(key, types.unionof(reference, types.singleton(nil)))
		else
			result:setreadproperty(key, DependencyView(instance))
		end
	end
	return result
end

type function Options(input: type)
	const configuration = ConfigTable(input)
	const props = Props(configuration)
	const options = types.newtable()
	const none = types.singleton(nil)
	options:setreadproperty(types.singleton("Key"), types.unionof(types.string, none))
	options:setreadproperty(types.singleton("Props"), props)
	if configuration:readproperty(types.singleton("Requires")) then
		const overrides = Dependencies(configuration, types.singleton(true))
		options:setreadproperty(types.singleton("Dependencies"), types.unionof(overrides, none))
	end
	if none:issubtypeof(props) then
		return types.unionof(options, types.string, none)
	end
	return options
end

export type AddOptions<TConfig> = Options<TConfig>

type function CreateInstance(input: type, extension: type)
	const configuration = ConfigTable(input)
	assert(extension:is("table"), "Extension must be a table")

	const function createImplementation(root: type, state: type, methods: type)
		const object = types.newtable()
		const metatable = types.newtable()

		object:setproperty(types.singleton("Root"), root)
		object:setreadproperty(types.singleton("State"), state)

		-- Reuse the implementation as the receiver of its own methods. Otherwise
		-- every receiver can duplicate the full Entity/World type graph.
		local signatures: type? = nil
		for key, field in methods:properties() do
			const methodType = field.read
			if methodType and methodType:is("function") then
				const parameters = methodType:parameters()
				const arguments = parameters.head
				const receiver = arguments and arguments[1]
				const metatableType = receiver and receiver:is("table") and receiver:metatable()
				if
					arguments
					and metatableType
					and metatableType:readproperty(types.singleton("__index")) == methods
				then
					const target = signatures or types.copy(methods)
					signatures = target
					arguments[1] = object
					const signature = types.newfunction(parameters, methodType:returns(), methodType:generics())
					target:setreadproperty(key, signature)
					if field.write == methodType then
						target:setwriteproperty(key, signature)
					end
				end
			end
		end
		metatable:setproperty(types.singleton("__index"), signatures or methods)

		object:setmetatable(metatable)

		return object
	end

	const result = types.newtable()

	result:setproperty(types.singleton("Name"), types.string)
	result:setproperty(types.singleton("_destroyed"), types.boolean)

	if configuration:readproperty(types.singleton("Requires")) then
		result:setreadproperty(types.singleton("Dependencies"), Dependencies(configuration, types.singleton(false)))
	end

	const props = Props(configuration)
	const replicated = configuration:readproperty(types.singleton("Replicated"))
	const mayMirror = replicated
		and not replicated:issubtypeof(types.singleton(false))
		and not configuration:readproperty(types.singleton("Server"))
	result:setproperty(
		types.singleton("Props"),
		if mayMirror then types.unionof(props, types.singleton(nil)) else props
	)

	local state = types.singleton(nil)
	if const createState = configuration:readproperty(types.singleton("CreateState")) then
		assert(createState:is("function"), "CreateState must be a function")

		const returns = createState:returns()

		assert(returns.head, "CreateState must return a value")

		const headState = returns.head[1]

		assert(headState, "CreateState must return a value")
		assert(headState:is("table"), "CreateState must return a table")

		state = StateOf(headState)
	end
	result:setreadproperty(types.singleton("State"), state)

	if const contract = configuration:readproperty(types.singleton("Network")) then
		const server = configuration:readproperty(types.singleton("Server"))
		const client = configuration:readproperty(types.singleton("Client"))
		assert(server or client, "Network requires a server or client implementation")
		assert(not (server and client), "Network must have a single side")
		const side = if server then "Server" else "Client"
		const open = assert(contract:readproperty(types.singleton(side)), "Expected a Network.Define contract")
		const returns = open:returns()
		const head = assert(returns.head, "Missing network return type")
		const endpoint = assert(head[1], "Missing endpoint")
		result:setreadproperty(types.singleton("Network"), endpoint)
	end

	for _, name in { "Shared", "Server", "Client" } do
		const key = types.singleton(name)
		const property = configuration:readproperty(key)

		if not property then
			continue
		end

		assert(property:is("table"), `{name} must be a table`)

		const implementation = createImplementation(result, state, property)

		result:setproperty(key, implementation)
	end

	for key, property in extension:properties() do
		assert(not result:readproperty(key), "Extension cannot override an existing component property")

		if property.read and not property.write then
			result:setreadproperty(key, property.read)
		elseif property.read then
			result:setproperty(key, property.read)
		end
	end

	return result
end

type BaseConfig = {
	read Name: string,
}

type RuntimeConfig = {
	read Network: { read _open: (number) -> unknown }?,
	read Requires: unknown,
	read Name: string,
	read CreateState: ((unknown) -> unknown)?,

	read Shared: unknown,
	read Server: unknown,
	read Client: unknown,
}

export type PropsOf<TConfig> = Props<TConfig>

export type Instance<TConfig, TExtension = {}> = CreateInstance<TConfig, TExtension> & {}

export type Definition<TConfig> = {
	read Name: string,
	read Config: TConfig,

	read Create: <TExtension>(
		extension: TExtension,
		props: PropsOf<TConfig>,
		initialState: unknown?
	) -> Instance<TConfig, TExtension>,
}

export type Template<TConfig> = Definition<TConfig> & {
	read WithServer: <TServer>(
		self: Definition<TConfig>,
		methods: TServer
	) -> Definition<TConfig & { Server: TServer }>,
	read WithClient: <TClient>(
		self: Definition<TConfig>,
		methods: TClient
	) -> Definition<TConfig & { Client: TClient }>,
}

export type Implementation<TState, TRoot, TMethods> = setmetatable<{
	Root: TRoot,
	read State: TState,
}, {
	__index: TMethods,
}>

type RuntimeRoot = {
	Name: string,
	State: unknown,
	Props: unknown,

	Shared: unknown,
	Server: unknown,
	Client: unknown,

	_destroyed: boolean,
}

const function createImplementation<TState, TRoot, TMethods>(
	root: TRoot,
	state: TState,
	implementation: TMethods
): Implementation<TState, TRoot, TMethods>
	return setmetatable({
		Root = root,
		State = state,
	}, {
		__index = implementation,
	})
end

const function createDefinition<TConfig>(configuration: TConfig & BaseConfig): Definition<TConfig>
	const runtime = configuration :: RuntimeConfig
	const flag = ((configuration :: unknown) :: { read Replicated: unknown }).Replicated
	assert(flag == nil or typeof(flag) == "boolean", "Replicated must be a boolean")

	const contract = runtime.Network
	if contract then
		assert(flag == true, "Network requires Replicated = true")
	end

	const createState = runtime.CreateState
	const shared = runtime.Shared
	const server = runtime.Server
	const client = runtime.Client

	return {
		Name = configuration.Name,
		Config = configuration,
		Create = function<TExtension>(
			extension: TExtension,
			props: PropsOf<TConfig>,
			initialState: unknown?
		): Instance<TConfig, TExtension>
			if runtime.Requires ~= nil then
				const context = extension :: unknown
				assert(
					typeof(context) == "table" and (context :: { [string]: unknown }).Dependencies,
					"Use Entity:AddComponent to resolve required components"
				)
			end
			local state
			if createState ~= nil then
				assert(typeof(createState) == "function", "CreateState must be a function or nil")
				const data = if initialState ~= nil then initialState else createState(props)
				assert(typeof(data) == "table", "CreateState must return a table")
				const context = (extension :: unknown) :: { read Scope: number? }
				state = StateStore.new(data :: { [string]: unknown }, initialState ~= nil, context.Scope)
			end

			const root: RuntimeRoot = {
				Name = configuration.Name,
				State = state,
				Props = props,

				Shared = nil,
				Server = nil,
				Client = nil,

				_destroyed = false,
			}

			if shared ~= nil then
				root.Shared = createImplementation(root, state, shared)
			end

			if server ~= nil then
				root.Server = createImplementation(root, state, server)
			end

			if client ~= nil then
				root.Client = createImplementation(root, state, client)
			end

			assert(typeof(extension) == "table", "Extension must be a table")

			const fields = root :: { [string]: unknown }

			for key, value in extension :: { [string]: unknown } do
				assert(
					key ~= "Name"
						and key ~= "State"
						and key ~= "Props"
						and key ~= "Network"
						and key ~= "Shared"
						and key ~= "Server"
						and key ~= "Client"
						and key ~= "_destroyed",
					`Reserved component key '{key}'`
				)

				fields[key] = value
			end

			if contract then
				assert((server ~= nil) ~= (client ~= nil), "Network requires a single component side")
				const scope = fields.Scope
				assert(typeof(scope) == "number", "Network requires an entity scope")
				fields.Network = contract._open(scope)
			end

			return root :: Instance<TConfig, TExtension>
		end,
	}
end

-- Copy only the outer table. Systems and Requires rely on definition identity.
const function specialize<TConfig, TSide>(
	definition: Definition<TConfig>,
	key: "Server" | "Client",
	methods: unknown
): Definition<TConfig & TSide>
	assert(typeof(methods) == "table", `{key} must be a table of methods`)
	const configuration = table.clone(definition.Config :: TConfig & BaseConfig)
	const fields = configuration :: { [string]: unknown }
	assert(fields.Server == nil and fields.Client == nil, "Specialize a shared definition without Server or Client")
	fields[key] = methods
	return createDefinition<<TConfig & TSide>>(configuration :: TConfig & TSide & BaseConfig)
end

function Component.Define<TConfig>(configuration: TConfig & BaseConfig): Template<TConfig>
	const base = createDefinition<<TConfig>>(configuration)
	return {
		Name = base.Name,
		Config = base.Config,
		Create = base.Create,
		WithServer = function<TServer>(self: Definition<TConfig>, methods: TServer)
			return specialize<<TConfig, { Server: TServer }>>(self, "Server", methods)
		end,
		WithClient = function<TClient>(self: Definition<TConfig>, methods: TClient)
			return specialize<<TConfig, { Client: TClient }>>(self, "Client", methods)
		end,
	}
end

return Component
