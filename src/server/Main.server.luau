--!strict
-- Server entry point. Requires the services and starts them in order.
-- GamePasses starts right after DataService so pass perks are cached before income/rolls run.

local Services = script.Parent.Services

local Remotes = require(script.Parent.Remotes)
local DataService = require(Services.DataService)
local GamePasses = require(Services.GamePasses)
local WeatherService = require(Services.WeatherService)
local EconomyService = require(Services.EconomyService)
local RollService = require(Services.RollService)
local PurchaseService = require(Services.PurchaseService)

Remotes.Start()
DataService.Start()
GamePasses.Start()
WeatherService.Start()
EconomyService.Start()
RollService.Start()
PurchaseService.Start()

print("[Server] started")
