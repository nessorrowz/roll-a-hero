--!strict
-- Server entry point. Requires the services and starts them in order.
-- GamePasses starts right after DataService so pass perks are cached before income/rolls run.
-- LuckService starts after GamePasses and WeatherService (its sources) and before the services that roll.

local Services = script.Parent.Services

local Remotes = require(script.Parent.Remotes)
local DataService = require(Services.DataService)
local GamePasses = require(Services.GamePasses)
local WeatherService = require(Services.WeatherService)
local LuckService = require(Services.LuckService)
local EconomyService = require(Services.EconomyService)
local PlotService = require(Services.PlotService)
local RollService = require(Services.RollService)
local PurchaseService = require(Services.PurchaseService)
local SkillService = require(Services.SkillService)
local LeaderboardService = require(Services.LeaderboardService)
local VipPerks = require(Services.VipPerks)
local BattleService = require(Services.BattleService)

Remotes.Start()
DataService.Start()
GamePasses.Start()
WeatherService.Start()
LuckService.Start()
EconomyService.Start()
PlotService.Start()
RollService.Start()
PurchaseService.Start()
SkillService.Start()
LeaderboardService.Start()
VipPerks.Start()
BattleService.Start()

print("[Server] started")
