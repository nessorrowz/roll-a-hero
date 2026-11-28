--!strict
-- Minimal typed signal. Handlers run in their own thread so one error cannot break the others.

export type Connection = {
	Connected: boolean,
	Disconnect: (self: Connection) -> (),
}

export type Signal<T...> = {
	Connect: (self: Signal<T...>, fn: (T...) -> ()) -> Connection,
	Once: (self: Signal<T...>, fn: (T...) -> ()) -> Connection,
	Fire: (self: Signal<T...>, T...) -> (),
	Wait: (self: Signal<T...>) -> T...,
	DisconnectAll: (self: Signal<T...>) -> (),
}

local Signal = {}

function Signal.new<T...>(): Signal<T...>
	local handlers: { [Connection]: (T...) -> () } = {}
	local self = {} :: Signal<T...>

	function self.Connect(_, fn: (T...) -> ()): Connection
		local connection = {} :: Connection
		connection.Connected = true
		function connection.Disconnect(c: Connection)
			c.Connected = false
			handlers[c] = nil
		end
		handlers[connection] = fn
		return connection
	end

	function self.Once(s, fn: (T...) -> ()): Connection
		local connection: Connection
		connection = s:Connect(function(...: T...)
			connection:Disconnect()
			fn(...)
		end)
		return connection
	end

	function self.Fire(_, ...: T...)
		for _, fn in table.clone(handlers) do
			task.spawn(fn, ...)
		end
	end

	function self.Wait(s): T...
		local thread = coroutine.running()
		s:Once(function(...: T...)
			task.spawn(thread, ...)
		end)
		return coroutine.yield()
	end

	function self.DisconnectAll(_)
		for connection in handlers do
			connection.Connected = false
		end
		table.clear(handlers)
	end

	return self
end

return Signal
