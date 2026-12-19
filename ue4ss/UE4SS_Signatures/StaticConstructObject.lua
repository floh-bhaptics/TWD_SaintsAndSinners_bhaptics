-- Tells UE4SS 3.0.1 where to find StaticConstructObject_Internal in this game.
-- Without it, UE4SS gives up with "PS scan timed out" and loads no mods.
-- Source: UE4SS, assets/CustomGameConfigs/Walking Dead Saints & Sinners (MIT license)

function Register()
    return "48 89 5C 24 10 48 89 6C 24 18 48 89 74 24 20 57 41 56 41 57 48 81 EC A0 01 00 00"
end

function OnMatchFound(MatchAddress)
    return MatchAddress
end
