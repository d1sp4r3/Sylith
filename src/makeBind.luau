--!strict

const Component = require(script.Parent.Component)
const Router = require(script.Parent.NetworkRouter)

const function makeBind<TContext>()
	return function<TConfig>(definition: Component.Definition<TConfig>)
		const configuration = definition.Config :: unknown
		const requires = (configuration :: { read Requires: unknown }).Requires
		return {
			IsBound = true :: true,
			Replicated = (configuration :: { read Replicated: unknown }).Replicated == true,
			Name = definition.Name,
			Requires = requires,

			Create = function(
				context: TContext,
				options: Component.AddOptions<TConfig>
			): Component.Instance<TConfig, TContext>
				const componentOptions = options :: unknown
				const props = if typeof(componentOptions) == "table"
					then (componentOptions :: { [string]: unknown }).Props
					else nil
				const initial = if typeof(componentOptions) == "table"
					then (componentOptions :: { [string]: unknown })._initialState
					else nil
				const instance = definition.Create(context, props :: Component.PropsOf<TConfig>, initial)
				-- On an already running entity, Init/Start can run before AddComponent returns.
				if typeof(componentOptions) == "table" then
					const address = (componentOptions :: { [string]: unknown })._address
					const network = ((instance :: unknown) :: { read Network: unknown }).Network
					if address and network then
						Router.Attach(network, address :: Router.Address)
					end
				end
				return instance
			end,
		}
	end
end

return makeBind
