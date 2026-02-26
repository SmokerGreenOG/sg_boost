Config = {}

Config.Debug = false
Config.UseLationUI = true

Config.Target = {
  PreferOxTarget = true
}

Config.Security = {
  EventRateLimitSeconds = 2,
  TokenExpirySeconds = 600,

  StartMaxDistance = 4.0,
  KeyMaxDistance = 4.0,
  UnlockMaxDistance = 6.0,
  DeliverMaxDistance = 8.0,

  MissionTimeoutSeconds = 20000
}

Config.Cooldowns = {
  AfterFinishSeconds = 600
}


Config.Storage = {
  Provider = 'json', -- 'json' of 'sql'
  JsonFile = 'data/points.json',
  SaveDebounceMs = 15000
}

Config.Ranks = {
  { id = 1, min = 0,    max = 1999,   bonus_pct = 5 },
  { id = 2, min = 2000, max = 3999,   bonus_pct = 10 },
  { id = 3, min = 4000, max = 5999,   bonus_pct = 15 },
  { id = 4, min = 6000, max = 100000, bonus_pct = 20 }
}


Config.Durations = {
  KeyStealSeconds = 15,
  LockpickSeconds = 8
}

Config.DrivePhase = { DefaultSeconds = 180 }


Config.Plate = {
  Prefix = 'STOLEN',
  Digits = 2
}

Config.Keys = {
  RequireInventoryItem = true,
  ItemName = 'boost_key',
  RemoveOnUnlock = true,
  RemoveOnDeliver = true
}

Config.Items = {
  LockpickItem = 'lockpick',
  ConsumeLockpickOnUse = true
}


Config.Reward = {
  BlackMoneyItem = 'black_money',
  ContractBlackMoney = { min = 50000, max = 75000 }
}

Config.Points = {
  Enabled = true,


  RewardPerContract = { min = 15, max = 35 },
  Milestone = {
    Points = 1000,
    BlackMoney = 100000
  }
}

Config.Hunt = {
  PlayerRadius = 250.0,
  PoliceRadius = 350.0
}

Config.Police = {
  Enabled = true,
  JobName = 'police',
  Jobs = { 'police', 'kmar' },
  TrackerUpdateMs = 1000,
  Blip = {
    Sprite = 225,
    Scale = 1.0,
    ShortRange = false
  }
}

Config.PoliceJobs = { 'police', 'kmar' }

Config.Dispatch = {
  Enabled = true,
  PreferTkDispatch = true,
  Title = 'Boost melding',
  Code = '10-60',
  Priority = 2,
  DurationSeconds = 60,
  Blip = { sprite = 225, scale = 1.0, colour = 1, flashes = true, text = 'Boost' }
}

Config.StartPed = {
  Coords = vector3(121.25, -1077.52, 29.19),
  Heading = 180.0,
  Model = 's_m_y_dealer_01'
}

Config.Contracts = {
  { label = 'Street', models = { 'italigton', 'furiawb', 'zinxy' } },
  { label = 'Sport',  models = { 'turismos', 'h4rxst2', 'kriegerty2' } },
  { label = 'SUV',    models = { 'district_d63' } }
}
