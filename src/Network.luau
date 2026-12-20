--!strict

const ReplicatedStorage = game:GetService("ReplicatedStorage")
const Players = game:GetService("Players")
const Scythe = require(script.Parent.Parent.Scythe)
const Router = require(script.Parent.NetworkRouter)
const runningOnServer = game:GetService("RunService"):IsServer()
const Network = {}
const defined: { [string]: boolean } = {}

-- ByteNet schemas carry the Luau type of the value they encode.
type Specification<T, Kind, Validator> = {
	read Kind: Kind,
	read Data: T,
	read Interval: number,
	read Validate: Validator,
}

function Network.Request<T>(
	schema: T,
	interval: number,
	validate: (T) -> boolean
): Specification<T, "Request", (T) -> boolean>
	assert(
		typeof(interval) == "number" and interval > 0 and interval < math.huge,
		"Expected a positive interval in seconds"
	)
	assert(typeof(validate) == "function", "Requests require a server validator")
	return { Kind = "Request", Data = schema, Interval = interval, Validate = validate }
end

function Network.Event<T>(schema: T): Specification<T, "Event", nil>
	return { Kind = "Event", Data = schema, Interval = 0, Validate = nil }
end

type function View(specifications: type, side: type, player: type)
	assert(specifications:is("table"), "Expected named packet specifications")
	const ports = types.newtable()
	const isServer = side:value() == "Server"
	const function functionType(arguments, returns)
		return types.newfunction({ head = arguments }, { head = returns })
	end
	for name, property in specifications:properties() do
		const specification = assert(property.read, "Missing packet")
		const kind = assert(specification:readproperty(types.singleton("Kind")), "Expected Request or Event")
		const payload = assert(specification:readproperty(types.singleton("Data")), "Expected packet schema")
		const port = types.newtable()
		if (kind:value() == "Request") == isServer then
			const callback = functionType(if isServer then { payload, player } else { payload }, {})
			port:setreadproperty(types.singleton("Listen"), functionType({ callback }, { functionType({}, {}) }))
		else
			const target = types.unionof(player, types.singleton(nil))
			port:setreadproperty(
				types.singleton("Send"),
				functionType(if isServer then { payload, target } else { payload }, { types.boolean })
			)
		end
		ports:setreadproperty(name, port)
	end
	const result = types.newtable()
	result:setreadproperty(types.singleton("Packets"), ports)
	return result
end

export type Contract<T> = {
	read Server: (Scythe.Scope) -> View<T, "Server", Player>,
	read Client: (Scythe.Scope) -> View<T, "Client", Player>,
	read _open: (Scythe.Scope) -> unknown,
}

-- ByteNet builds struct indices in declaration order. Build payload schemas
-- in the shared factory, then generate envelope structs in sorted order.
function Network.Define<T>(name: string, factory: () -> T): Contract<T>
	assert(typeof(name) == "string" and name ~= "" and not defined[name], `Duplicate or invalid network '{name}'`)
	const ByteNet = require(script.Parent.Parent.ByteNetMax)
	const namespace = "ECF_" .. name
	if not runningOnServer then
		const storage = assert(ReplicatedStorage:WaitForChild("BytenetStorage", 15), "Missing ByteNet storage")
		const value = storage:WaitForChild(namespace, 15)
		assert(value and value:IsA("StringValue") and value.Value ~= "", `Missing server network '{name}'`)
	end
	const rules: { [string]: Router.Rule } = {}
	const function build()
		const specifications = (
			factory() :: unknown
		) :: { [string]: Specification<unknown, string, ((unknown) -> boolean)?> }
		assert(typeof(specifications) == "table", "Expected named packet specifications")
		const names: { string } = {}
		for key, specification in specifications do
			assert(typeof(key) == "string" and key ~= "", "Expected a packet name")
			assert(typeof(specification) == "table" and specification.Data ~= nil, `Invalid packet '{key}'`)
			assert(specification.Kind == "Request" or specification.Kind == "Event", `Invalid packet '{key}'`)
			if specification.Kind == "Request" then
				assert(typeof(specification.Validate) == "function", `Request '{key}' requires a validator`)
				const interval = specification.Interval
				assert(
					typeof(interval) == "number" and interval > 0 and interval < math.huge,
					`Request '{key}' requires a finite positive interval`
				)
			end
			table.insert(names, key)
		end
		table.sort(names)
		const packets: { [string]: unknown } = {}
		for _, key in names do
			const specification = specifications[key]
			rules[key] = {
				Request = specification.Kind == "Request",
				Interval = specification.Interval,
				Validate = specification.Validate,
			}
			packets[key] = ByteNet.definePacket({
				value = ByteNet.struct({
					Id = ByteNet.uint32,
					Slot = ByteNet.uint32,
					Sequence = ByteNet.uint32,
					Data = specification.Data,
				}),
			})
		end
		return { packets = packets, queries = {} }
	end
	const define = (
		ByteNet.defineNamespace :: unknown
	) :: (string, typeof(build)) -> { packets: { [string]: Router.Packet } }
	assert(not defined[name], `Duplicate network '{name}'`)
	defined[name] = true
	const succeeded, result = pcall(define, namespace, build)
	if not succeeded then
		defined[name] = nil
		error(result, 0)
	end
	const packets = result.packets
	for key, packet in packets do
		Router.Register(packet, rules[key])
	end

	const function open(scope: Scythe.Scope)
		return Router.Open(packets, rules, scope)
	end
	const function service(scope: Scythe.Scope)
		const view = open(scope)
		Router.Attach(view, {
			Id = 0,
			Slot = 0,
			Visible = function(player: Player)
				return player.Parent == Players
			end,
		})
		return view
	end
	return {
		_open = open,
		Server = function(scope: Scythe.Scope): View<T, "Server", Player>
			assert(runningOnServer, "Server service endpoint is server-only")
			return (service(scope) :: unknown) :: View<T, "Server", Player>
		end,
		Client = function(scope: Scythe.Scope): View<T, "Client", Player>
			assert(not runningOnServer, "Client service endpoint is client-only")
			return (service(scope) :: unknown) :: View<T, "Client", Player>
		end,
	}
end

return Network
