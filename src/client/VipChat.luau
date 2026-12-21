--!strict
-- VIP chat tag (MON-01). TextChatService (the modern chat) lets each client restyle incoming messages with
-- OnIncomingMessage; it adds a gold "[VIP]" before the name of any sender whose Player has the `Pass_VIP`
-- attribute, which the server's GamePasses sets from UserOwnsGamePassAsync. Cosmetic only.
-- OnIncomingMessage is a single callback: if another module ever needs it, merge the logic here.
-- Does nothing under the legacy chat (ChatVersion = LegacyChatService).

local Players = game:GetService("Players")
local TextChatService = game:GetService("TextChatService")

local VIP_ATTRIBUTE = "Pass_VIP"
local TAG = '<font color="#FFC846">[VIP]</font> '

local VipChat = {}

local started = false

function VipChat.start()
	if started then
		return
	end
	started = true
	TextChatService.OnIncomingMessage = function(message: TextChatMessage): TextChatMessageProperties?
		local source = message.TextSource
		if not source then
			return nil
		end
		local sender = Players:GetPlayerByUserId(source.UserId)
		if not sender or sender:GetAttribute(VIP_ATTRIBUTE) ~= true then
			return nil
		end
		local properties = Instance.new("TextChatMessageProperties")
		properties.PrefixText = TAG .. message.PrefixText
		return properties
	end
end

return VipChat
