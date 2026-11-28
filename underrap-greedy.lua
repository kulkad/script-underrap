do
    local realWarn = warn
    local realPrint = print
    -- Jangan sembunyikan log server-hop/auto-rejoin; pesan ini diperlukan
    -- untuk mengetahui alasan refresh, rate-limit, atau teleport gagal.
    local blocked = {}

    local function shouldBlock(msg)
        local m = tostring(msg or "")
        for idx = 1, #blocked do
            if string.find(m, blocked[idx], 1, true) then
                return true
            end
        end
        return false
    end

    warn = function(...)
        if shouldBlock(select(1, ...)) then return end
        realWarn(...)
    end

    print = function(...)
        if shouldBlock(select(1, ...)) then return end
        realPrint(...)
    end
end
print("[Silent Filter] Aktif")

--// Blade Ball Trade Plaza - Underrap Scanner
--// Revised:
--// 1. Emote name menggunakan ReplicatedStorage.Misc.Emotes -> Attribute "EmoteName"
--// 2. Sword image menggunakan ReplicatedInstances:GetInstance("Swords", itemKey)
--// 3. TextureID dari MeshPart/SpecialMesh dipakai sebagai thumbnail Discord
--// 4. Semua webhook dikirim SELESAI terlebih dahulu
--// 5. Setelah webhook selesai, scanner baru server hop
--// 6. Normal server hop memakai browser remote dengan Public Server API sebagai fallback
--// 7. Auto-rejoin memakai Retry prompt + Public Server API fallback
--// + AUTO-BUY & SALES CHART (ditambahkan)

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local HttpService = game:GetService("HttpService")
local TeleportService = game:GetService("TeleportService")
local Workspace = game:GetService("Workspace")

local LocalPlayer = Players.LocalPlayer

-- Anti-idle supaya gak kena kick AFK
task.spawn(function()
    while task.wait(15) do
        pcall(function()
            local char = LocalPlayer.Character
            if char and char:FindFirstChildOfClass("Humanoid") then
                local hum = char:FindFirstChildOfClass("Humanoid")
                if hum and hum.Health > 0 then
                    LocalPlayer:Move(Vector3.new(0, 0, 0), true) -- reset input
                    task.wait(0.1)
                    LocalPlayer:Move(Vector3.new(0, 0, 0), false)
                end
            end
        end)
    end
end)

--==================================================
-- CONFIG
--==================================================

local UNDERRAP_THRESHOLDS = {
    LOW = 10,
    MID = 3,
    HIGH = 3,
    ["100K+"] = 3,
}

local DEEP_UNDERRAP_PERCENT = 50
-- Rule tambahan untuk sword RAP kecil
local LOW_RAP_THRESHOLD = 750        -- RAP < 700
local LOW_RAP_MIN_DIFF = 70          -- selisih minimal 60 RAP (ubah ke 70 kalau mau)

local DEBUG = false
local DUMP_RAW_DATA = false

local SAFE_MODE = false
local SAFE_SCAN_COOLDOWN_SECONDS = 10
local SAFE_HOP_COOLDOWN_SECONDS = 20
local SAFE_MAX_WEBHOOKS_PER_SCAN = 40
local WEBHOOK_DELAY_SECONDS = 0.3
local BOOTH_LOAD_DELAY_SECONDS = 0.2
local BOOTH_LOAD_TIMEOUT_SECONDS = 20
local BOOTH_LOAD_POLL_SECONDS = 0.75
local BOOTH_LOAD_STABLE_READS = 3

local ENABLE_SERVER_HOP = true
local TELEPORT_DELAY_SECONDS = 2
local SERVER_BROWSER_RETRY_SECONDS = 8
local SERVER_API_MAX_PAGES_PER_SEARCH = 5

local lastScanAt = 0
local scanInProgress = false
-- Forward declaration; implementasi memakai ServerBrowserTeleport.
local serverHop

--==================================================
-- AUTO-BUY CONFIG (TAMBAHAN)
--==================================================

local AUTO_BUY_ENABLED = true   -- matikan kalau gak mau auto-buy
-- Nilai di AUTO_BUY_LIST = GAP di bawah RAP untuk item tersebut.
-- Contoh: ["Queen Blade"] = 1500 berarti max beli = RAP terbaru - 1500.
-- Atur gap tiap item sendiri; nilai awal 1500 hanyalah placeholder.

local AUTO_BUY_LIST = {
    ["Pulseheart Set"] = 400, 
    --["Cosmic Wrath"] = 5000, 
    ["Lily Katana"] = 400, 
    ["Snowball Launcher"] = 350, 
    ["Floppy Chicken"] = 350, 
    ["Sitting"] = 200, 
    ["Neo-Neko Needle"] = 100, 
    ["Look At Me!"] = 200, 
    ["Moonflower Greatsword"] = 350, 
    ["Strawberry Cake Blade"] = 100, 
    ["Star Wand"] = 300, 
    ["Crystal Dual Sword Swing"] = 100, 
    ["Queen Blade"] = 2000, 
    ["Meowstruck"] = 250, 
    ["Red Moon Katana"] = 350, 
    ["Gravelight"] = 400, 
    ["Hellfire King"] = 300, 
    ["Hollow Oath Katana"] = 300, 
    ["Black Oni Katana"] = 300, 
    ["Enchanted Bluerose"] = 250, 
    ["Glacialis Requiem"] = 250, 
    ["Crystal Blade"] = 200, 
    ["Riftspike Reaper"] = 300, 
    ["Oceanic Reaper"] = 250, 
    ["All-Star Striker"] = 200, 
    ["Skeleton Bride"] = 500, 
    ["Y2K Blade"] = 150, 
    ["North Blade"] = 200, 
    ["Dual Chroma set"] = 1000, 
    ["Chroma Scythe"] = 500, 
    ["The Curse"] = 400, 
    ["Dual Yin Yang Greatsword"] = 500, 
    ["Prismatic Odachi"] = 300, 
    ["Shark"] = 300, 
    ["Aetherion"] = 200, 
    ["Crimson Backblade"] = 250, 
    ["Thorned Sovereign"] = 300,     
    ["Calamity Guardian"] = 200, 
    ["Amethyst Backblade"] = 250, 
    ["Ethereal Bombardment"] = 250, 
    ["Nebula Sniper"] = 300, 
    ["Soulrender Scythe"] = 250, 
    ["Candycane Sniper"] = 200, 
    ["Draconic Greatsword"] = 300, 
    ["Venomlight Scythe"] = 300, 
    ["Santa Greatsword"] = 250, 
    ["Dual Black Cat Scythe"] = 250, 
    ["Red Ninja Star"] = 250, 
    ["Pink Ninja Star"] = 250, 
    ["Starshooter Rapier"] = 200, 
    ["Blue Oni Katana"] = 300, 
    ["Pink Oni Katana"] = 300, 
    ["Purple Oni Katana"] = 300, 
    ["Dual Wonderwisp Greatsword"] = 400, 
    ["Pearl Angel Katana"] = 400, 
    ["Dual Eternal Greatsword"] = 400, 
    ["Chroma Ninja Star"] = 350, 
    ["Hellwing Set"] = 400, 
    ["Halberd"] = 350, 
    ["Paw Punch"] = 400, 
    ["Guardian of the underworld"] = 500, 
    ["Devil Greatsword"] = 350, 
    ["Frostbound Latern"] = 350, 
    ["Poisoned Bunny"] = 400, 
    ["Crystal Fairyblade"] = 400, 
    ["Green Ninja Katana"] = 400, 
    ["Red Ninja Katana"] = 450, 
    ["Blue Ninja katana"] = 400, 
    ["Void Blade"] = 250, 
    ["Abyssal Blade"] = 250, 
    ["Cloud"] = 1000, 
    ["Crystal Greatblade"] = 250, 
    ["Kitty Katana"] = 500, 
    ["Viral Piercer"] = 500, 
    ["Neo-Neko Katana"] = 150, 
    ["Witch's Curse"] = 200, 
    ["Wind Thorn"] = 300, 
    ["Jackolantern"] = 1000, 
    ["Eternal Piercer"] = 1000, 
    ["Valentine Hearts"] = 700, 
    ["Tiger's Katana"] = 1000, 
    ["Love For You"] = 700, 
    ["Chroma Blade"] = 700, 
    ["King Blade"] = 2000, 
    ["Puppy"] = 1500, 
    ["Pink Ninja Katana"] = 500, 
    ["Flaming Sword"] = 300, 
    ["Pillow"] = 300, 
    ["Royal Duality"] = 4000, 
    ["Holy Blade"] = 250, 
    ["Higanbana Katana"] = 400, 
    ["Moonflower Katana"] = 3000, 
    ["Evil Deal"] = 400, 
    ["Kitty Rocket"] = 700, 
    ["Cat Paw"] = 1000, 
    ["Brutality Affection Bat"] = 500, 
    ["Borealis"] = 1000, 
    ["Celestial Whisper"] = 1000, 
    ["Reindeer"] = 1000, 
    ["The Conjurer"] = 250, 
    --["Siam Ember Axe"] = 98000,
    --["Zombie Slide"] = 100000,
    ["Prince Blade"] = 500, 
    ["Slime"] = 500, 
    ["Aligned Constellation"] = 350, 
    ["Dancinha"] = 500, 
    ["Riftflare Katana"] = 400, 
    ["Fox Katana"] = 500, 
    ["Milk & Cookies"] = 400, 
    ["Kraken"] = 500, 
    ["Sakura's Requiem"] = 350, 
    ["Hitman"] = 500, 
    ["Angel Greatsword"] = 350, 
    --["Bunny"] = 120000,
    --["Ranked Season 15 Top 50"] = 31000,
    ["Icebound Dominus"] = 4000, 
    ["Regret Blades"] = 2000, 
    ["Eternum Galepiercer"] = 1000, 
    ["Phantom Chase"] = 100, 
    ["Wicked Crow"] = 400, 
    ["Hug"] = 1000, 
    ["Black Ninja Katana"] = 700, 
    ["Loving Backblade"] = 1000, 
    --["T-Rex"] = 11500,
    ["Jolly Scythe Set"] = 250, 
    ["Kitty Launcher"] = 1300, 
    ["Fallen Angel"] = 1300, 
    ["Chroma Ninja Katana"] = 1500, 
    ["Chroma Seal"] = 1500, 
    --["Seraphim"] = 39000,
    ["Montagem Miau"] = 400, 
    ["Legs Kickin'"] = 500, 
    ["Winter Wolf"] = 1400, 
    ["Dual Leviathan Set"] = 400, 
    ["Gothic Bunny Blade"] = 100, 
    ["Rabicasada"] = 300, 
    ["Jackpot"] = 400, 
    ["Popular"] = 250, 
    ["Kitty Launcher Emote"] = 400, 
    ["Crab Rave"] = 350, 
    --["Luna Bala"] = 1900,
    --["Floating Sword"] = 2300,
    ["Orbital [NEBULA YORU]"] = 300, 
    ["Phantom Ops"] = 1000, 
    ["Emperor Blade"] = 200, 
    ["Floating Hearts Aura"] = 150, 
    ["Menacing"] = 80, 
    ["Lumen Petal"] = 80, 
    ["Rosarium Blade"] = 80, 
    ["Rose Blade"] = 80, 
    ["Arachne Blade"] = 70, 
    ["Black Cat Blade"] = 70, 
    ["Sinister Blade"] = 70, 
    ["Eternal Nightmare"] = 100, 
    ["Wicked Reaper"] = 70, 
    ["Samurai Katana"] = 70, 
    ["Final Phase"] = 70, 
    ["Corrupted Loveblade"] = 70, 
    ["Purity Blade"] = 70, 
    ["Rose Gift"] = 800, 
    ["Trust Fall"] = 150, 
    ["Dansen"] = 80, 
    ["Hazy Katana"] = 70, 
    ["Really Shy"] = 50, 
    ["Parrot Dance"] = 90, 
    ["Festive Toast"] = 50, 
    ["Dual Crystal Greatblade"] = 80, 
    ["Poisoned Bunny Emote"] = 100, 
    ["Poisoned Bunny Explosion"] = 100, 
}

-- Pencocokan nama item dibuat case-insensitive dan dipakai bersama
-- oleh pengecekan sales history serta logika auto-buy.
local function findAutoBuyGap(name)
    if name == nil then return nil end
    local targetName = string.lower(tostring(name))
    for listName, gap in pairs(AUTO_BUY_LIST) do
        if string.lower(listName) == targetName then
            return tonumber(gap)
        end
    end
    return nil
end

-- Item berikut hanya boleh dibeli kalau listing-nya varian NORMAL.
-- Listing Finisher, Mount, atau Accessory akan dilewati Auto-Buy.
local AUTO_BUY_NORMAL_ONLY_ITEMS = {
    ["Moonflower Katana"] = true,
    ["Jackolantern"] = true,
    ["Red Ninja Katana"] = true,
    ["Green Ninja Katana"] = true,
    ["Blue Ninja Katana"] = true,
    ["Pink Ninja Katana"] = true,
    ["Black Ninja Katana"] = true,
    ["Chroma Ninja Katana"] = true,
    ["Chroma Blade"] = true,
    ["Winter Wolf"] = true,
    ["Reindeer"] = true,
}

local function isNormalOnlyAutoBuyItem(name)
    if name == nil then return false end
    local targetName = string.lower(tostring(name))
    for listName in pairs(AUTO_BUY_NORMAL_ONLY_ITEMS) do
        if string.lower(listName) == targetName then
            return true
        end
    end
    return false
end

--==================================================
-- SALES HISTORY CONFIG (TAMBAHAN)
--==================================================

local SALES_HISTORY_DAYS = 6
local MIN_SALES_COUNT = 50

-- Syarat auto-buy untuk under-100 dan under-50%
local AUTO_BUY_MIN_DAYS_WITH_SALES = 2          -- minimal berapa hari yang mencapai target
local AUTO_BUY_MIN_DAILY_SALES = 30             -- target penjualan per hari

--==================================================
-- WEBHOOK DELAY CONFIG
--==================================================
local SECOND_WEBHOOK_DELAY = 7  -- detik (recommended 10-15)
local ENABLE_SERVER2_WEBHOOK = false  -- ⬅️ ubah ke true kalau mau aktifkan Server 2
local ENABLE_SERVER2_HOP_WAIT = false -- ⬅️ true kalau mau nunggu S2 kelar sebelum hop

--==================================================
-- CLOUDFLARE WEBHOOK RELAY
-- URL Discord disimpan sebagai Secret di Cloudflare, bukan di script publik.
-- Access Key dimasukkan lewat popup sekali dan disimpan lokal oleh executor.
--==================================================
local RELAY_ENDPOINT = "https://discord-webhook-relay.underrap-scanner.workers.dev/notify"
local RELAY_KEY_FILE = "underap_relay_access_key.txt"
local RELAY_ACCESS_KEY = nil

-- Alias biar kode lama yang pakai `AUTO_BUY_LIST[itemName]` tetep jalan
-- (gak perlu diubah kalau kamu udah fix dari sebelumnya)

print("[Scanner] ✅ Loaded - Auto Buy " .. (AUTO_BUY_ENABLED and "ON" or "OFF"))

--==================================================
-- MANUAL BOOSTED LIST
--==================================================

local BOOSTED_ITEMS = {
    ["Coconut Failure"] = true,
    ["Sword of Order"] = true,
    ["Chroma Fortune Cleaver"] = true,
    ["Glacial Blade"] = true,
    ["Dual Axolotl Blade"] = true,
    ["Yin Yang Katana"] = true,
    ["Radiant Duckling Explosion"] = true,
    ["Fragmented Wallblade"] = true,
    ["Tidewither"] = true,
    ["Zodiac Parasol"] = true,
    ["Starlight Axe"] = true,
    ["Ranked Season 15 Top 200"] = true,
    ["Serene Blade"] = true,
    ["Chroma Blade Emote"] = true,
    ["Neon Tempest"] = true,
    ["Shatterflight Bird Explosion"] = true,
    ["Sakura Katana"] = true,
    ["Sugarcoated Saber"] = true,
    ["Ryuzakura Katana Explosion"] = true,
    ["Ryuzakura Katana Emote"] = true,
    ["Verdant Thorn Blade"] = true,
    ["Solblade Sentinel"] = true,
    ["Dual Verdant Thorn Blade"] = true,
    ["Bubble Blaster"] = true,
    ["Thorns Vines"] = true,
    ["Cherub Emote"] = true,
    ["Dual Lumina Blade"] = true,
    ["Crystal Reaperblade"] = true,
    ["Ranked Season 19 Top 50"] = true,
    ["Ranked Season 18 Top 50"] = true,
    ["Dragon Explosion"] = true,
    ["Ranked Season 20 Top 200"] = true,
    ["Ranked Season 20 Top 50"] = true,
    ["Shackled Celestial"] = true,
    ["Ranked Season 18 Top 200"] = true,
    ["Ranked Season 19 Top 200"] = true,
    ["King Blade"] = true,
    ["Hallow's Edge"] = true,
    ["Yin Yang Scythe"] = true,
    ["Divinity Blade"] = true,
    ["Chrono's Descent"] = true,
    ["Eclipse Gleam"] = true,
    ["Azurethorn Blade"] = true,
    ["Necrotic Ruler"] = true,
    ["Phantom Ops"] = true,
    ["Aetherial Azure Katana"] = true,
    ["Titanbreaker Zweilhander"] = true,
    ["Eclipse Warden"] = true,
    ["Bloom Shuriken"] = true,
    ["Ranked Season 4 Top 100 Sword"] = true,
    ["Ether Blade"] = true,
    ["Frosted Cards"] = true,
    ["Ferocitus' Awakening"] = true,
    ["Soulbloom Blade"] = true,
    ["Winter Warrior"] = true,
    ["Gothic Heartpiercer Bow"] = true,
    ["Zephyr Blade"] = true,
    ["Super Bow"] = true,
    ["Wavelight Greatblade"] = true,
    ["Dual Gothic Heartpiercer Blade"] = true,
    ["Wisteria Blade"] = true,
    ["Runic Scythe"] = true,
    ["Shadow Dragger"] = true,
    ["Titanbreaker"] = true,
    ["Royal Relic Bow"] = true,
    ["Block Buster"] = true,
    ["Twilight Bite"] = true,
    ["Thronebreaker"] = true,
    ["Lover's Scythe"] = true,
    ["Why???"] = true,
    ["Twilight Twinkle"] = true,
    ["Quantum Leap"] = true,
    ["Sunkissed Scythe"] = true,
    ["Crystal Scissors"] = true,
    ["Skull King"] = true,
    ["Falling Down"] = true,
    ["Dual Stellar Blade"] = true,
    ["Blackhole Sword"] = true,
    ["Glacial Dominance"] = true,
    ["Sakura Scythe"] = true,
    ["Prismatic Harvester"] = true,
    ["Infinite Blade"] = true,
    ["Witch's Broom"] = true,
    ["Spring Slicer"] = true,
    ["Dual Shadow Kunai"] = true,
    ["Masked Horror Blade"] = true,
    ["Mothyx Blade"] = true,
    ["Radiant Duckling Lance"] = true,
    ["Ghostfish Blade"] = true,
    ["Astral Sword"] = true,
    ["Singularity Scythe"] = true,
    ["Nightclaw Blade"] = true,
    ["Lumina Bow"] = true,
    ["Awakened Subversion"] = true,
    ["Gleaming Katana"] = true,
    ["Cyber Scythe"] = true,
    ["Awakened Megatooth Relic"] = true,
    ["Dual Frog Blasters"] = true,
    ["Primordial Lance"] = true,
    ["Ranked Season 6 Top 50"] = true,
    ["Dawnpiercer"] = true,
    ["Aetherial Azure Reckoner"] = true,
    ["Nightshade Saber"] = true,
    ["Voltfire Blade"] = true,
    ["Starfish Blade"] = true,
    ["Ocean Surfer"] = true,
    ["Knighthood"] = true,
    ["Prismatic Gem Blade"] = true,
    ["Royal Throne"] = true,
    ["Gravebone Scythe"] = true,
    ["Blackhole Gauntlets"] = true,
    ["Onyx Katana"] = true,
    ["Pastel Spear"] = true,
    ["Solar Saber"] = true,
    ["Remastered Linked Sword"] = true,
    ["Prince Legacy Scythe"] = true,
    ["Prince Legacy Blade"] = true,
    ["Nature Cards"] = true,
    ["Nebula Katana"] = true,
    ["Crystal Ribbon Blade"] = true,
    ["Dual Stellar Revolver"] = true,
    ["FROSTWALL"] = true,
    ["Doom's Whisper"] = true,
    ["New Dawn Reaver"] = true,
    ["Dual Aetherial Kunai"] = true,
    ["Lover's Axe"] = true,
    ["Gothic Heartpiercer Blade"] = true,
    ["River Dragon Blade"] = true,
    ["Verdant Thorn Lance"] = true,
    ["Timeless Greatsword"] = true,
    ["Kitty Katana Explosion"] = true,
    ["Kitty's Big Hug"] = true,
    ["Venom's Wrath"] = true,
    ["Ethereal"] = true,
    ["Lunar Parasol"] = true,
    ["Toxic Reaper"] = true,
    ["Starfish Scythe"] = true,
    ["Ranked Season 11 Champion"] = true,
    ["Chroma Pearlblade"] = true,
    ["Dual Chroma Blasters"] = true,
    ["Relic Scythe"] = true,
    ["Chilling Breath"] = true,
    ["Necrotic Burst"] = true,
    ["Ranked Season 15 Champion"] = true,
    ["Hidden Beast Scythe"] = true,
    ["Purple Heart"] = true,
    ["Celestial Awakening"] = true,
    ["Rose Twinblade"] = true,
    ["Nebula Warrior"] = true,
    ["Skeleton Groove"] = true,
    ["Eclipse Soul Blade"] = true,
    ["Ragdoll's Furr'plosion"] = true,
    ["Dark Prince"] = true,
    ["Dark Prince Guardian"] = true,
    ["Seraphim Emote"] = true,
    ["Berry Edge"] = true,
    ["Dual Sea Sovereign"] = true,
    ["Love Blade"] = true,
    ["Serpentbane"] = true,
    ["Ranked Season 21 Champion"] = true,
    ["Crownslayer"] = true,
    ["Royal Relic Crown"] = true,
    ["Dragon's Omen"] = true,
    [""] = true,
    [""] = true,
    [""] = true,
    [""] = true,
    [""] = true,
    [""] = true,
    [""] = true,
    [""] = true,
    [""] = true,
    [""] = true,
    [""] = true,
    ["Plasma Gauntlets"] = true,
    ["Crystal Hammer"] = true,
    ["Void Scythe"] = true,
    ["Inferno Lance"] = true,
    ["Inferno Katana"] = true,
    ["Water Slasher"] = true,
    ["Reborn Wings Blade"] = true,
    ["Lumenshell Scythe"] = true,
    ["Frostbite Annihilator"] = true,
    ["Primordial Loop Explosion"] = true,
    ["Dual Primordial Blade"] = true,
    ["Primordial Dust Explosion"] = true,
    ["Dark Lotus Scythe"] = true,
    ["Harmonic Staff"] = true,
    ["Primordial Blade"] = true,
    ["Festive Bow"] = true,
    ["Heart of Winter"] = true,
    ["Dragon Scythe"] = true,
    ["Rosefire Scythe"] = true,
    ["Aurora Spirit"] = true,
    ["Sunknight's Sword"] = true,
    ["Awakened Architect"] = true,
    ["Bloom Katana"] = true,
    ["Golden Crescent Bow"] = true,
    ["Raven Scythe"] = true,
    ["Ranked Season 4 Top 25 Sword"] = true,
    ["Twilight Blade"] = true,
    ["Ranked Season 13 Champion"] = true,
    ["Dual Jolly Fan"] = true,
    ["Empyrean Greatblade"] = true,
    ["Infinite Scythe"] = true,
    ["Elemental Masterblade"] = true,
    ["Kurogin Scythe"] = true,
    ["Heart Blade"] = true,
    ["Serpent's Coreplosion"] = true,
    ["Blizzard Slayer"] = true,
    ["Zeus' Lightning"] = true,
    ["Dual Lucky Fan"] = true,
    ["Wispwind Reaper"] = true,
    ["Hero of Hope Saber"] = true,
    ["Rose Wand"] = true,
    ["Frostblade"] = true,
    ["Royal Relic Blade"] = true,
    ["Emerald Greatsword"] = true,
    ["Hidden Beast Blade"] = true,
    ["Dual Pumpkin Fan"] = true,
    ["Dual Luminara"] = true,
    ["Supernova Beam"] = true,
    ["Headless Horror"] = true,
    ["Venomsanct"] = true,
    ["Blossom Dragon"] = true,
    ["Spooky Sightblade"] = true,
    ["Cyborg Blade"] = true,
    ["Divine Ruin Blade"] = true,
    ["Phoenix's Rise"] = true,
    ["Solaredge Longsword"] = true,
    ["Dual Frost Saber"] = true,
    ["Plasma Blasters"] = true,
    ["Dunestrike Scimitar"] = true,
    ["Aurora Edge"] = true,
    ["Dual Widowbloom Blades"] = true,
    ["Velvet Blade"] = true,
    ["Obsidian Blade"] = true,
    ["Phoenix Rebirth Emote"] = true,
    ["Malice Parasol"] = true,
    ["Ranked Season 5 Top 200"] = true,
    ["Widow's Garden"] = true,
    ["Jade Blade"] = true,
    ["Widowbloom Blade"] = true,
    ["Burnt Relic"] = true,
    ["Empyrean Fortress"] = true,
    ["Clan Ascendancy"] = true,
    ["New Years Slicer"] = true,
    ["Dual Frosted Gleam"] = true,
    ["Ranked Season 20 Champion"] = true,
    ["Dual Sakura Fan"] = true,
    ["Frog"] = true,
    ["Y2K Blade"] = true,
    ["Dual Aurum Etherius"] = true,
    ["Inferno Greatscythe"] = true,
    ["Awakened Winter's Touch"] = true,
    ["Fire Dragon"] = true,
    ["Peachborne Blade"] = true,
    ["Lumina Spear"] = true,
    ["Frozen Doomblade"] = true,
    ["Runic Blade"] = true,
    ["Lunar Bloom"] = true,
    ["Sandstorm Slasher"] = true,
    ["Ranked Season 13 Top 200"] = true,
    ["Princess Katana"] = true,
    ["Festive Blade"] = true,
    ["Floral Slicer"] = true,
    ["Ranked Season 19 Champion"] = true,
    ["Keyblade"] = true,
    ["Curse of the Nile"] = true,
    ["Tropical Thunder"] = true,
    ["Casual Failure"] = true,
    ["Lightning Dagger"] = true,
    ["Dual Devil Katana"] = true,
    ["Blade of Eras"] = true,
    ["Crystal Reaver"] = true,
    ["Galactic Annihilation"] = true,
    ["Widowbloom Bow"] = true,
    ["Masked Horror Scythe"] = true,
    ["Duet of Destruction"] = true,
    ["Chaos Dagger"] = true,
    ["Turkey Slayer"] = true,
    ["Axolotl Scythe"] = true,
    ["Oni Claws"] = true,
    ["Cloud Summon"] = true,
    ["Avis Scythe"] = true,
    ["Mummy's Curse"] = true,
    ["Resolution Blade"] = true,
    ["Off with your Head"] = true,
    ["New Years Greatsword"] = true,
    ["Valkyrien Blade"] = true,
    ["Skeleton Phantom"] = true,
    ["Rose Railgun"] = true,
    ["Rosefire Blade"] = true,
    ["Inferno Sword"] = true,
    ["Tsunami Blade"] = true,
    ["Winter's Wrath"] = true,
    ["Thankful Cheer"] = true,
    ["Ethereal Collapse"] = true,
    ["New Year's Lance Emote"] = true,
    ["Winged Warrior"] = true,
    ["Long-nosed Scythe"] = true,
    ["Lantern Shuffle"] = true,
    ["Sunbeam Flash"] = true,
    ["Ice King Staff"] = true,
    ["Soulreaper's Scythe"] = true,
    ["Drone Flight"] = true,
    ["Butterfly Wingsword"] = true,
    ["Dual Frost Blasters"] = true,
    ["Dual Divine Ruin Blades"] = true,
    ["Dual Summer Fans"] = true,
    ["Frost Monarch Saber"] = true,
    ["Eternal Clockwork"] = true,
    ["Gilded Harvest"] = true,
    ["Frosted Trails"] = true,
    ["Frying Windmill"] = true,
    ["Mythical Enchanter"] = true,
    ["Proposal"] = true,
    ["Skeleton Dance"] = true,
    ["Skeleton Juggle"] = true,
    ["Weeping Angel"] = true,
    ["Wreath Shot"] = true,
    ["Zeus' Revenge"] = true,
    ["2025"] = true,
    ["Eternal Autumn"] = true,
    ["Sunshine Saber"] = true,
    ["Evil Cyborg Blade"] = true,
    ["Strawberry Cake Lance"] = true,
    ["Umbra Spear"] = true,
    ["Event Horizon"] = true,
    ["Awakened Venomweaver"] = true,
    ["Fortune Cleaver"] = true,
    ["Blizzard Smash"] = true,
    ["Blue Hexplosion"] = true,
    ["Brazil Explosion"] = true,
    ["Celestial Energy"] = true,
    ["Celestial Dawn Blade"] = true,
    ["Champion's Triumph"] = true,
    ["Divine Ruin Lore"] = true,
    ["Dragon Slayer"] = true,
    ["Fate's Fracture"] = true,
    ["France Explosion"] = true,
    ["Frosted Burst"] = true,
    ["Germany Explosion"] = true,
    ["Hex Impact"] = true,
    ["Dual Hacker Scythe"] = true,
    ["Golden Scatter"] = true,
    ["Masked Horror Explosion"] = true,
    ["Kyoi Pond"] = true,
    ["Tropical Splash"] = true,
    ["Waterplosion"] = true,
    ["Aetherwatch Scythe"] = true,
    ["Alienated Backblade"] = true,
    ["Allseeing Seer"] = true,
    ["Allseeing Spear"] = true,
    ["Amethyst Greatsword"] = true,
    ["Ancient Iceblade"] = true,
    ["Angelic Cleaver"] = true,
    ["Astral Axe"] = true,
    ["Astraea Blade"] = true,
    ["Aurora Carver"] = true,
    ["Aurora's Ice Staff"] = true,
    ["Autumn Sovereign"] = true,
    ["Awakened Ashblade"] = true,
    ["Awakened Eclipse Desire"] = true,
    ["Awakened Ethereal Scythe"] = true,
    ["Awakened Kraken's Wraith"] = true,
    ["Azure Thunderbolt"] = true,
    ["Lumenwing Bow"] = true,
    ["Arctic King's Blade"] = true,
    ["Ranked Season 14 Champion"] = true,
    ["Blackhole Scythe"] = true,
    ["Blade of the Damned"] = true,
    ["Blade of the Fallen King"] = true,
    ["Bloodline Blade"] = true,
    ["Blossom Scythe"] = true,
    ["Blossom Blade"] = true,
    ["Bloomlight Greatscythe"] = true,
    ["Blue Bunny Katana"] = true,
    ["Brazil Football"] = true,
    ["Bunny Staff"] = true,
    ["Celestial Spear"] = true,
    ["Celestial Staff"] = true,
    ["Champion's Excalibur"] = true,
    ["Chroma DJ"] = true,
    ["Nebula Scythe"] = true,
    ["Chroma DJ Emote"] = true,
    ["Chrome Dracula Blade"] = true,
    ["Clockwork Blueblade"] = true,
    ["Cloud Sword"] = true,
    ["Coconut Crusher"] = true,
    ["Coral Greatsword"] = true,
    ["Corrupted Bow"] = true,
    ["Corrupted Frostblade"] = true,
    ["Crimson Katana"] = true,
    ["Nightclaw Scythe"] = true,
    ["Cyber Cleaveblade"] = true,
    ["Cyber King's Sword"] = true,
    ["Cyber Slasher"] = true,
    ["Cybotic Greatsword"] = true,
    ["Divine Ruin Bow"] = true,
    ["Divine Sword"] = true,
    ["Double Sided Prismatic"] = true,
    ["Draconic Blade"] = true,
    ["Dream Scythe"] = true,
    ["Dual Astral Vanguard"] = true,
    ["Dual Bloom Katana"] = true,
    ["Dual Chroma Energy Sword"] = true,
    ["Dual Cyber Sickle"] = true,
    ["Dual Cyborg Blade"] = true,
    ["Dual Demonic Greatsword"] = true,
    ["Dual Elemental Masterblade"] = true,
    ["Dual Emperor's Lance"] = true,
    ["Dual Fire Katana"] = true,
    ["Dual Fire Blasters"] = true,
    ["Dual Golden Fang"] = true,
    ["Dual Holo Fan"] = true,
    ["Dual Hacker Scythe (Finisher)"] = true,
    ["Dual Kitsune Blade"] = true,
    ["Dual Nature Kunai"] = true,
    ["Dual Nebula Blasters"] = true,
    ["Dual Neon Vipers"] = true,
    ["Dual New Years Fan"] = true,
    ["Dual Star Staffs"] = true,
    ["Dual Summer Scythe"] = true,
    ["Dual Wispwind Reaper"] = true,
    ["Eclipse Warblade"] = true,
    ["Electro Katana"] = true,
    ["Emberfang Blade"] = true,
    ["Enchanted Greatsword"] = true,
    ["England Football"] = true,
    ["Evil Runics Blade"] = true,
    ["Eternal Shield"] = true,
    ["Fallen Cherub's Blade"] = true,
    ["Festive Chakram"] = true,
    ["Festive Scythe"] = true,
    ["Firebloom Scythe"] = true,
    ["Flood Serpent"] = true,
    ["Flowering Sword"] = true,
    ["Forsaken Riftide"] = true,
    ["France Football"] = true,
    ["Frostbloom Lance"] = true,
    ["Germany Football"] = true,
    ["Gleaming Sakura"] = true,
    ["Ghostly Vengeance"] = true,
    ["Gold Vanity Blade"] = true,
    ["Golden Aeroblades"] = true,
    ["Golden Katana"] = true,
    ["Golden Nunchucks"] = true,
    ["Golden Slicer"] = true,
    ["Heavenly Sword"] = true,
    ["Hydrocore Detonation"] = true,
    ["Hibiscus Blade"] = true,
    ["Ice King's Bow"] = true,
    ["Ice Warrior"] = true,
    ["Ironrose Lance"] = true,
    ["Lumenwing Blade"] = true,
    ["Bloomveil Kunai"] = true,
    ["Play Sword"] = true,
    ["Amber Edge"] = true,
    ["Amber Edge Emote"] = true,
    ["Bloodmoon Blade"] = true,
    ["Inferno Reaver"] = true,
    ["Iridescent Stormblade"] = true,
    ["Kraken Scythe"] = true,
    ["Radiant Duckling Kunai"] = true,
    ["Kurogin Katana"] = true,
    ["Laser Twinblade"] = true,
    ["Lemonade Slicer"] = true,
    ["Lightning Cards"] = true,
    ["Monarch Shield"] = true,
    ["Moonlight Blade"] = true,
    ["Mortal's Demise"] = true,
    ["New Year's Lance"] = true,
    ["New Year's Spear"] = true,
    ["Northstar Reaper"] = true,
    ["Ogre's Axe"] = true,
    ["Periastron's Glory"] = true,
    ["Permafrost Flowerblade"] = true,
    ["Permafrost Staff"] = true,
    ["Phantom Blade"] = true,
    ["Phantom Warrior"] = true,
    ["Plasma Beam Blade"] = true,
    ["Plasma Blasters (Finisher)"] = true,
    ["Poison Ivy"] = true,
    ["Ranked NA Season 2 Top 100 Sword"] = true,
    ["Ranked NA Season 2 Top 25 Sword"] = true,
    ["Ranked Season 10 Top 50"] = true,
    ["Ranked Season 10 Champion"] = true,
    ["Ranked Season 10 Top 200"] = true,
    ["Ranked Season 11 Top 200"] = true,
    ["Ranked Season 11 Top 50"] = true,
    ["Ranked Season 12 Champion"] = true,
    ["Ranked Season 12 Top 200"] = true,
    ["Ranked Season 12 Top 50"] = true,
    ["Ranked Season 14 Top 50"] = true,
    ["Ranked Season 16 Champion"] = true,
    ["Ranked Season 16 Top 50"] = true,
    ["Ranked Season 17 Champion"] = true,
    ["Ranked Season 17 Top 50"] = true,
    ["Ranked Season 18 Champion"] = true,
    ["Ranked Season 2 Top 200 Sword"] = true,
    ["Ranked Season 2 Top 50 Sword"] = true,
    ["Ranked Season 3 Top 50 Sword"] = true,
    ["Ranked Season 5 Champion"] = true,
    ["Ranked Season 6 Champion"] = true,
    ["Ranked Season 6 Top 200"] = true,
    ["Ranked Season 7 Champion"] = true,
    ["Ranked Season 7 Top 200"] = true,
    ["Ranked Season 7 Top 50"] = true,
    ["Ranked Season 8 Top 50"] = true,
    ["Ranked Season 8 Top 1"] = true,
    ["Ranked Season 8 Top 200"] = true,
    ["Ranked Season 8 Champion"] = true,
    ["Ranked Season 9 Champion"] = true,
    ["Ranked Season 9 Top 200"] = true,
    ["Ranked Season 9 Top 50"] = true,
    ["Raven Greatsword"] = true,
    ["Resolution Rumble Warrior"] = true,
    ["Riftflare Blade"] = true,
    ["Santa's Wrecker"] = true,
    ["Savior Greatsword"] = true,
    ["Sci Fi Blade"] = true,
    ["Shadow Cards"] = true,
    ["Skullsplitter"] = true,
    ["Silk Divinity Blade"] = true,
    ["Snowstorm Sabre"] = true,
    ["Snowveil Blade"] = true,
    ["Solarflare Glaive"] = true,
    ["Spectral Crescent"] = true,
    ["Sundue Slash"] = true,
    ["Sunspike"] = true,
    ["Super Quantum"] = true,
    ["Sword of the Sun"] = true,
    ["Sylvan Blade"] = true,
    ["Twisted Rosemary Blade"] = true,
    ["USA Football"] = true,
    ["Valkyrien Scythe"] = true,
    ["Valor's Rage"] = true,
    ["Vampire Saw"] = true,
    ["Vampire Sickle"] = true,
    ["Voidstrike Blade"] = true,
    ["Water Bow"] = true,
    ["Wildheart"] = true,
    ["Haidilao Dance"] = true,
    ["Wintery Greatblade"] = true,
    ["Wrapped Froststaff"] = true,
    ["Yuleflame"] = true,
    ["Singularity Katana"] = true,
    ["Zephyr Scythe"] = true,
    ["Blackhole Katana"] = true,
    ["Flower Katana"] = true,
    ["Stardust Katana"] = true,
    ["Stellar Blade"] = true,
    ["Souless Katana"] = true,
    ["Shadow Dagger"] = true,
    ["Firebloom Blade"] = true,
    ["Pumpkin Blade"] = true,
    ["Serene Scythe"] = true,
    ["Blazing Azure Talon"] = true,
}


--==================================================
-- DYNAMIC BOOST DETECTOR (diadaptasi dari underfix.lua)
--==================================================
local DYNAMIC_BOOST_CONFIG = {
    Enabled = true,
    HistoryDays = 30,
    CacheTTL = 30 * 60,
    RecentDays = 7,
    NewItemWindowDays = 10,
    MinimumStableDays = 5,
    StableRangePercent = 15,
    StableAverageMovePercent = 8,
    StableDriftPercent = 10,
    DeclinePercent = 10,
    DeclineMoveShare = 0.60,
    UnstableRangePercent = 25,
    UnstableAverageMovePercent = 12,
    UnstableSingleMovePercent = 20,
    RegistryFile = "boosted_item_registry.json",
Whitelist = {
-- Item di sini tidak pernah dimasukkan ke cache/webhook boost.
-- Bisa pakai nama saja atau format "Type:Nama Item" (tidak sensitif huruf besar/kecil).
["Chroma Blade"] = true,
["Blossom Dragon"] = true,
["Bloom Shuriken"] = true,
["Icebound Dominus"] = true,
["Ice Warrior"] = true,
["Kingdom's Blade"] = true,
["Kitsune"] = true,
["Noob"] = true,
["Ranked Season 15 Top 50"] = true,
["Ranked Season 12 Top 50"] = true,
["Sandstorm Slasher"] = true,
["Seraphim"] = true,
["Whitefire Blade"] = true,
["Avis Scythe"] = true,
["Bunny"] = true,
["Bloomlight Greatscythe"] = true,
["Duet of Destruction"] = true,
["Fire Dragon"] = true,
["Frog"] = true,
["Frost Dragon"] = true,
["Galactic Veilpiercer"] = true,
["Guardian Spear"] = true,
["Icarus' Scythe"] = true,
["Keyblade"] = true,
["Rose Backsword"] = true,
["Rose Railgun"] = true,
["Sci Fi Axe"] = true,
["Siam Ember Axe"] = true,
["Tidewither"] = true,
["Venom Blade"] = true,
["Water Bow"] = true,
["Pink Ninja Katana"] = true,
["Chroma Fortune Cleaver"] = true,
["Aethertech Blade"] = true,
["Clockwork Blueblade"] = true,
["Polar Bear"] = true,
["reindeer"] = true, 
["Chroma Ninja Katana"] = true, 
    ["Deathrider"] = true, 
    ["Queen Blade (Finisher)"] = true, 


},
ForceBoost = {
["Skeleton Dance"] = true,
["Riftflare Blade"] = true,
["Blue Bunny Katana"] = true,
["Kitsune"] = true,
["Ranked Season 12 Top 50"] = true,
["Sandstorm Slasher"] = true,
["Blossom Dragon"] = true,
["Kingdom Blade"] = true,
["Dual Chroma Blasters"] = true,
["Solblade Sentinel"] = true,
["Celestial Dawn Blade"] = true,
["Dual Nebula Blasters"] = true,
["Ranked Season 16 Top 50"] = true,
["Blossom Dragon (Finisher)"] = true,
["Stardust Katana"] = true,
["Blossom Blade"] = true,
["Blade of the Fallen King"] = true,
["Dual Wispwind Reaper"] = true,
["Chroma DJ"] = true,
["Ranked Season 13 Top 200"] = true,
    ["Zeus' Lightning (Finisher)"] = true,
    ["Rose Wand"] = true,
    ["Germany Football"] = true,
    ["Clockwork Blueblade"] = true,
    ["Ice Warrior"] = true,
    ["Eternal Clockwork"] = true,
    ["Lunar Parasol"] = true,
    ["Dream Scythe"] = true,
    ["Dual Cyber Sickle (Finisher)"] = true,
    ["Kitty's Big Hug"] = true,

    




},
}

-- ForceBoost juga mencakup seluruh MANUAL BOOSTED LIST milik jas.txt.
for boostedName, enabled in pairs(BOOSTED_ITEMS) do
    if enabled and type(boostedName) == "string" and boostedName ~= "" then
        DYNAMIC_BOOST_CONFIG.ForceBoost[boostedName] = true
    end
end

--==================================================
-- MANUAL NUKE LIST
--==================================================

local NUKE_ITEMS = {
    ["Eternal Piercer"] = 31500,
    ["Rose gift"] = 11700,
    ["Eternum Galepiercer"] = 9000,
    ["Blossom Katana"] = 6300,
    ["Brutality Affection Bat"] = 7300,
    ["Zombie Slide"] = 110000,
}

--==================================================
-- RAP TIERS
--==================================================

local RAP_TIERS = {
    { Name = "LOW", Min = 300, Max = 3000 },
    { Name = "MID", Min = 3001, Max = 9999 },
    { Name = "HIGH", Min = 10000, Max = 99999 },
    { Name = "100K+", Min = 100000, Max = math.huge },
}

--==================================================
-- REQUEST
--==================================================

local REQUEST =
    request
    or http_request
    or (syn and syn.request)

local function safeRequest(options, retries)
    if type(options) ~= "table" or not REQUEST then
        return nil
    end

    local success, response = pcall(function()
        return REQUEST({
            Url = options.Url,
            Method = options.Method or "GET",
            Headers = options.Headers,
            Body = options.Body,
        })
    end)

    if success then
        return response
    end

    return nil
end

local function getResponseBody(response)
    if type(response) ~= "table" then
        return nil
    end

    return response.Body or response.body
end

local function canDoScan()
    return os.clock() - lastScanAt >= SAFE_SCAN_COOLDOWN_SECONDS
end

--==================================================
-- SAFE REQUIRE (retry kalau module belum siap)
--==================================================

local function safeRequire(module, label, maxAttempts)
    maxAttempts = maxAttempts or 10

    for attempt = 1, maxAttempts do
        local success, result = pcall(function()
            return require(module)
        end)

        if success and result then
            print("[Scanner] ✅ Module loaded:", label or "unknown")
            return result
        end

        warn(
            "[Scanner] ⚠️ Gagal require " .. tostring(label)
            .. " (attempt " .. attempt .. "/" .. maxAttempts .. "): "
            .. tostring(result)
        )

        if attempt < maxAttempts then
            task.wait(2)  -- tunggu 2 detik sebelum retry
        end
    end

    warn("[Scanner] ❌ Gagal load module:", label)
    return nil
end

--==================================================
-- GET CONTROLLERS
--==================================================

--==================================================
-- WAIT GAME FULLY LOADED
--==================================================
do
    local startTime = os.time()
    local loadTimeout = 180  -- 3 menit, lebih aman

    while not game:IsLoaded() do
        task.wait(0.5)

        if os.time() - startTime > loadTimeout then
            warn("[Scanner] Game gak kelar load " .. loadTimeout .. " detik, stop.")
            return
        end
    end
    task.wait(3)  -- buffer buat replication
end

--==================================================
-- ROBUST WaitForChild (gak crash kalau nil)
--==================================================
local function waitChildSafe(parent, name, timeout)
    if not parent then return nil end
    local deadline = os.clock() + (timeout or 30)
    repeat
        local c = parent:FindFirstChild(name)
        if c then return c end
        task.wait(0.5)
    until os.clock() >= deadline
    return nil
end

--==================================================
-- GET CONTROLLERS (RETRY 2X)
--==================================================
local Controllers = waitChildSafe(ReplicatedStorage, "Controllers", 30)

if not Controllers then
    warn("[Scanner] Controllers timeout. Tunggu 15 detik, retry...")
    task.wait(15)
    Controllers = waitChildSafe(ReplicatedStorage, "Controllers", 60)
end

if not Controllers then
    warn("[Scanner] ❌ Controllers gagal 2x. Stop script (server gak ready).")
    return  -- guard lu bakal restart via queue berikutnya
end

local Trading = waitChildSafe(Controllers, "Trading", 30)
local Booth = waitChildSafe(Controllers, "Booth", 30)

if not Trading or not Booth then
    warn("[Scanner] ❌ Trading/Booth gak ditemukan. Stop.")
    return
end

local BoothControllerModule = waitChildSafe(Booth, "BoothController", 30)
local RAPControllerModule = waitChildSafe(Trading, "RAPController", 30)

if not BoothControllerModule or not RAPControllerModule then
    warn("[Scanner] ❌ Controller modules gak ditemukan. Stop.")
    return
end

-- REQUIRED MODULES (INI YANG HILANG!)
local BoothController = safeRequire(BoothControllerModule, "BoothController")
local RAPController = safeRequire(RAPControllerModule, "RAPController")

if not BoothController or not RAPController then
    warn("[Scanner] ❌ Gagal require controller modules. Stop.")
    return
end

--==================================================
-- REPLICATED INSTANCES
--==================================================

--==================================================
-- REPLICATED INSTANCES
--==================================================

local ReplicatedInstancesModule =
    ReplicatedStorage.Shared:WaitForChild("ReplicatedInstances", 30)

local ReplicatedInstances =
    safeRequire(ReplicatedInstancesModule, "ReplicatedInstances")

if not ReplicatedInstances then
    warn("[Scanner] ❌ Gagal load ReplicatedInstances. Stop script.")
    return
end

-- ItemInfo/Inventory dipakai untuk icon item dan key RAP yang membedakan varian.
local SharedModules = ReplicatedStorage:WaitForChild("Shared", 30)
local ItemInfoModule = SharedModules and SharedModules:WaitForChild("ItemInfo", 30)
local ItemInfo = ItemInfoModule and safeRequire(ItemInfoModule, "ItemInfo", 3)

local InventoryModule = SharedModules and SharedModules:WaitForChild("Inventory", 30)
local InventoryContainer = InventoryModule and safeRequire(InventoryModule, "Inventory", 3)
local Inventory = type(InventoryContainer) == "table" and InventoryContainer.Client or nil

if not ItemInfo then
    warn("[ITEM IMAGE] ItemInfo tidak tersedia; icon akan memakai fallback model/texture.")
end

--==================================================
-- EMOTE DATABASE
--==================================================

local Misc =
    ReplicatedStorage:WaitForChild("Misc")

local EmotesFolder =
    Misc:WaitForChild("Emotes")

--==================================================
-- BOOTH REPLION
--==================================================

local BoothListings =
    BoothController.BoothListings

if not BoothListings then
    warn("[Scanner] BoothListings tidak tersedia.")
    return
end

print("[Scanner] BoothListings ditemukan:", BoothListings)

--==================================================
-- SALES HISTORY & AUTO-BUY (TAMBAHAN)
--==================================================

local NetModule =
    ReplicatedStorage.Packages:WaitForChild("Net", 30)

local Net =
    safeRequire(NetModule, "Net")

if not Net then
    warn("[Scanner] ❌ Gagal load Net. Stop script.")
    return
end

local RAPHistoryRequest =
    Net:RemoteFunction("RequestRAPHistory")

--==================================================
-- SERVER BROWSER REMOTES (mengikuti Pasted text(1).txt)
--==================================================
local Shared = ReplicatedStorage:WaitForChild("Shared", 30)
local ServerBrowserDataModule = Shared and Shared:WaitForChild("ServerBrowserData", 30)
local UniverseIdsModule = Shared and Shared:WaitForChild("UniverseIds", 30)
local ServerBrowserData = ServerBrowserDataModule
    and safeRequire(ServerBrowserDataModule, "ServerBrowserData", 3)
local UniverseIds = UniverseIdsModule
    and safeRequire(UniverseIdsModule, "UniverseIds", 3)

local RefreshServerBrowser
local ServerBrowserTeleport
pcall(function()
    RefreshServerBrowser = Net:RemoteFunction("RefreshServerBrowser")
    ServerBrowserTeleport = Net:RemoteFunction("ServerBrowserTeleport")
end)

if not ServerBrowserData then
    warn("[SERVER HOP] ServerBrowserData tidak tersedia; normal server hop tidak dapat membaca browser.")
end
if not UniverseIds then
    warn("[SERVER HOP] UniverseIds tidak tersedia; normal server hop tidak dapat menentukan plaza.")
end
if not RefreshServerBrowser or not ServerBrowserTeleport then
    warn("[SERVER HOP] Remote browser belum tersedia (RefreshServerBrowser/ServerBrowserTeleport).")
end

-- HTTP request dipakai khusus fallback auto-rejoin melalui Public Server API.
local httpRequest = REQUEST
local globalEnvironment = getgenv and getgenv() or _G

--==================================================
-- ACCESS KEY CLOUDFLARE RELAY
--==================================================
-- Normalize first: clipboard pastes can include invisible whitespace/newlines.
-- Access keys generated by the PowerShell helper use Base64URL characters only.
local function normalizeRelayAccessKey(value)
    if type(value) ~= "string" then
        return nil
    end

    local cleaned = value:gsub("%s+", "")
    if #cleaned < 32 or #cleaned > 100 then
        return nil
    end

    for index = 1, #cleaned do
        local byte = string.byte(cleaned, index)
        local isDigit = byte >= 48 and byte <= 57
        local isUpper = byte >= 65 and byte <= 90
        local isLower = byte >= 97 and byte <= 122
        local isDash = byte == 45
        local isUnderscore = byte == 95
        if not (isDigit or isUpper or isLower or isDash or isUnderscore) then
            return nil
        end
    end

    return cleaned
end

local function isValidRelayAccessKey(value)
    return normalizeRelayAccessKey(value) ~= nil
end

local function getStoredRelayAccessKey()
    local cached = normalizeRelayAccessKey(globalEnvironment.__UNDERAP_RELAY_ACCESS_KEY)
    if cached then
        globalEnvironment.__UNDERAP_RELAY_ACCESS_KEY = cached
        return cached
    end

    if type(readfile) == "function" then
        local ok, saved = pcall(function()
            if type(isfile) == "function" and not isfile(RELAY_KEY_FILE) then
                return nil
            end
            return readfile(RELAY_KEY_FILE)
        end)
        local cleaned = ok and normalizeRelayAccessKey(saved) or nil
        if cleaned then
            globalEnvironment.__UNDERAP_RELAY_ACCESS_KEY = cleaned
            return cleaned
        end
    end

    return nil
end

local function promptForRelayAccessKey()
    local guiParent
    if type(gethui) == "function" then
        local ok, result = pcall(gethui)
        if ok and result then guiParent = result end
    end
    if not guiParent then
        local ok, result = pcall(function()
            return game:GetService("CoreGui")
        end)
        if ok and result then guiParent = result end
    end
    if not guiParent then
        local ok, result = pcall(function()
            return LocalPlayer:WaitForChild("PlayerGui", 10)
        end)
        if ok and result then guiParent = result end
    end
    if not guiParent then
        warn("[WEBHOOK RELAY] Tidak bisa membuka popup Access Key; webhook dinonaktifkan untuk sesi ini.")
        return false
    end

    local finished = false
    local enteredKey = nil
    local screenGui
    local createOk, createError = pcall(function()
        local existing = guiParent:FindFirstChild("UnderRapRelayKeyPrompt")
        if existing then existing:Destroy() end

        screenGui = Instance.new("ScreenGui")
        screenGui.Name = "UnderRapRelayKeyPrompt"
        screenGui.ResetOnSpawn = false
        screenGui.IgnoreGuiInset = true
        screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling

        local frame = Instance.new("Frame")
        frame.Name = "Main"
        frame.Size = UDim2.fromOffset(420, 238)
        frame.Position = UDim2.new(0.5, -210, 0.5, -119)
        frame.BackgroundColor3 = Color3.fromRGB(24, 27, 34)
        frame.BorderSizePixel = 0
        frame.Parent = screenGui

        local corner = Instance.new("UICorner")
        corner.CornerRadius = UDim.new(0, 12)
        corner.Parent = frame

        local stroke = Instance.new("UIStroke")
        stroke.Color = Color3.fromRGB(75, 145, 255)
        stroke.Thickness = 1.5
        stroke.Parent = frame

        local title = Instance.new("TextLabel")
        title.BackgroundTransparency = 1
        title.Position = UDim2.fromOffset(18, 14)
        title.Size = UDim2.new(1, -36, 0, 30)
        title.Font = Enum.Font.GothamBold
        title.Text = "Under RAP — Webhook Relay"
        title.TextColor3 = Color3.fromRGB(245, 247, 250)
        title.TextSize = 18
        title.TextXAlignment = Enum.TextXAlignment.Left
        title.Parent = frame

        local description = Instance.new("TextLabel")
        description.BackgroundTransparency = 1
        description.Position = UDim2.fromOffset(18, 50)
        description.Size = UDim2.new(1, -36, 0, 42)
        description.Font = Enum.Font.Gotham
        description.Text = "Paste Access Key yang diberikan pemilik script. Key disimpan lokal, bukan di GitHub."
        description.TextColor3 = Color3.fromRGB(185, 192, 205)
        description.TextSize = 12
        description.TextWrapped = true
        description.TextXAlignment = Enum.TextXAlignment.Left
        description.Parent = frame

        local input = Instance.new("TextBox")
        input.Name = "AccessKeyInput"
        input.Position = UDim2.fromOffset(18, 104)
        input.Size = UDim2.new(1, -36, 0, 42)
        input.BackgroundColor3 = Color3.fromRGB(38, 43, 53)
        input.BorderSizePixel = 0
        input.ClearTextOnFocus = false
        input.Font = Enum.Font.Code
        input.PlaceholderText = "Paste Access Key di sini..."
        input.PlaceholderColor3 = Color3.fromRGB(130, 138, 152)
        input.Text = ""
        input.TextColor3 = Color3.fromRGB(245, 247, 250)
        input.TextSize = 13
        input.TextXAlignment = Enum.TextXAlignment.Left
        input.Parent = frame
        local inputPadding = Instance.new("UIPadding")
        inputPadding.PaddingLeft = UDim.new(0, 10)
        inputPadding.PaddingRight = UDim.new(0, 10)
        inputPadding.Parent = input
        local inputCorner = Instance.new("UICorner")
        inputCorner.CornerRadius = UDim.new(0, 7)
        inputCorner.Parent = input

        local status = Instance.new("TextLabel")
        status.Name = "Status"
        status.BackgroundTransparency = 1
        status.Position = UDim2.fromOffset(18, 151)
        status.Size = UDim2.new(1, -36, 0, 24)
        status.Font = Enum.Font.Gotham
        status.Text = "Access Key diperlukan untuk mengirim notifikasi."
        status.TextColor3 = Color3.fromRGB(170, 180, 195)
        status.TextSize = 11
        status.TextXAlignment = Enum.TextXAlignment.Left
        status.Parent = frame

        local saveButton = Instance.new("TextButton")
        saveButton.Name = "SaveButton"
        saveButton.Position = UDim2.fromOffset(18, 184)
        saveButton.Size = UDim2.new(1, -36, 0, 38)
        saveButton.BackgroundColor3 = Color3.fromRGB(55, 125, 235)
        saveButton.BorderSizePixel = 0
        saveButton.Font = Enum.Font.GothamBold
        saveButton.Text = "SAVE ACCESS KEY"
        saveButton.TextColor3 = Color3.fromRGB(255, 255, 255)
        saveButton.TextSize = 13
        saveButton.Parent = frame
        local buttonCorner = Instance.new("UICorner")
        buttonCorner.CornerRadius = UDim.new(0, 7)
        buttonCorner.Parent = saveButton

        saveButton.MouseButton1Click:Connect(function()
            local key = normalizeRelayAccessKey(input.Text or "")
            if not key then
                status.Text = "Key tidak valid. Periksa lalu paste ulang."
                status.TextColor3 = Color3.fromRGB(255, 125, 125)
                return
            end

            enteredKey = key
            RELAY_ACCESS_KEY = key
            globalEnvironment.__UNDERAP_RELAY_ACCESS_KEY = key

            local savedToFile = false
            if type(writefile) == "function" then
                savedToFile = pcall(function()
                    writefile(RELAY_KEY_FILE, key)
                end)
            end

            input.Text = ""
            status.Text = savedToFile
                and "Access Key tersimpan. Menutup..."
                or "Key aktif untuk sesi ini; file API executor tidak tersedia."
            status.TextColor3 = Color3.fromRGB(130, 230, 155)
            finished = true
        end)

        screenGui.Parent = guiParent
    end)

    if not createOk then
        warn("[WEBHOOK RELAY] Gagal membuat popup Access Key:", tostring(createError))
        return false
    end

    while not finished do
        if not screenGui or not screenGui.Parent then
            break
        end
        task.wait(0.1)
    end

    if screenGui then
        pcall(function() screenGui:Destroy() end)
    end

    return isValidRelayAccessKey(enteredKey or RELAY_ACCESS_KEY)
end

local function ensureRelayAccessKey()
    local savedKey = getStoredRelayAccessKey()
    if savedKey then
        RELAY_ACCESS_KEY = savedKey
        print("[WEBHOOK RELAY] Access Key lokal berhasil dimuat.")
        return true
    end

    print("[WEBHOOK RELAY] Access Key belum ada; membuka popup konfigurasi.")
    return promptForRelayAccessKey()
end

-- Penanda perpindahan server yang memang dimulai oleh normal server hop.
-- Mencegah PlayerRemoving/AncestryChanged menyalakan auto-rejoin kedua.
local function setNormalHopPending(target)
    globalEnvironment.__UNDERAP_NORMAL_HOP_PENDING = {
        JobId = game.JobId,
        TargetJobId = target and target.JobId or nil,
        PlaceId = target and target.PlaceId or game.PlaceId,
        StartedAt = os.clock(),
    }
end

local function clearNormalHopPending()
    local pending = globalEnvironment.__UNDERAP_NORMAL_HOP_PENDING
    if type(pending) ~= "table" or pending.JobId == game.JobId then
        globalEnvironment.__UNDERAP_NORMAL_HOP_PENDING = nil
    end
end

local function isNormalHopPending()
    local pending = globalEnvironment.__UNDERAP_NORMAL_HOP_PENDING
    if type(pending) ~= "table" then
        return false
    end
    if pending.JobId ~= game.JobId then
        globalEnvironment.__UNDERAP_NORMAL_HOP_PENDING = nil
        return false
    end
    local startedAt = tonumber(pending.StartedAt)
    if startedAt and os.clock() - startedAt > 30 then
        globalEnvironment.__UNDERAP_NORMAL_HOP_PENDING = nil
        return false
    end
    return true
end

--==================================================
-- PURCHASE REMOTE
--==================================================
local PurchaseRemote
do
    -- Method 1: pakai Net wrapper (paling clean)
    local ok, remote = pcall(function()
        return Net:RemoteFunction("PurchaseBoothListing")
    end)
    if ok and remote then
        PurchaseRemote = remote
        print("[AUTO-BUY] ✅ PurchaseRemote via Net:RemoteFunction")
    else
        -- Method 2: fallback cari child langsung di raw net module
        -- NOTE: nama child di-hash, jadi harus pakai hash yang benar
        local rawNet = ReplicatedStorage.Packages._Index["sleitnick_net@0.1.0"].net
        local candidates = {
            "RF/1d1f814219810f62184eda83bcbd465a4904a2003d8d4840e0c26872e0f68392",
            "RF/PurchaseBoothListing",
            "PurchaseBoothListing",
        }
        for _, name in ipairs(candidates) do
            local child = rawNet:FindFirstChild(name)
            if child and child:IsA("RemoteFunction") then
                PurchaseRemote = child
                print("[AUTO-BUY] ✅ PurchaseRemote via raw module:", name)
                break
            end
        end
    end
end

if not PurchaseRemote then
    warn("[AUTO-BUY] ❌ PurchaseRemote nil! Auto-buy tidak akan jalan.")
else
    print("[AUTO-BUY] ✅ PurchaseRemote ready")
end

local SalesHistoryCache = {}

local function getSalesHistory(itemType, itemKey)
    if not itemType or not itemKey then
        return nil
    end

    local cacheKey = tostring(itemType) .. ":" .. tostring(itemKey)

    if SalesHistoryCache[cacheKey] ~= nil then
        return SalesHistoryCache[cacheKey] or nil
    end

    local endDate = DateTime.now()
    local startDate = DateTime.fromUnixTimestamp(endDate.UnixTimestamp - SALES_HISTORY_DAYS * 86400)

    local success, requestSuccess, points = pcall(function()
        local invokeSuccess, history = RAPHistoryRequest:InvokeServer(itemType, itemKey, startDate, endDate)
        return invokeSuccess, history
    end)

    if not success or not requestSuccess or typeof(points) ~= "table" then
        SalesHistoryCache[cacheKey] = false
        if DEBUG then
            warn("[SALES HISTORY] Request failed:", itemType, itemKey)
        end
        return nil
    end

    local totalSales = 0
    local rapTotal = 0
    local rapPointCount = 0
    local daily = {}

    for _, point in ipairs(points) do
        if typeof(point) == "table"
            and typeof(point.Date) == "DateTime"
            and tonumber(point.RAP)
            and tonumber(point.Count)
        then
            local utcDate = point.Date:ToUniversalTime()
            local day = DateTime.fromUniversalTime(utcDate.Year, utcDate.Month, utcDate.Day)
            local dayKey = day.UnixTimestamp
            local dayData = daily[dayKey]

            if not dayData then
                dayData = {
                    date = day,
                    rapTotal = 0,
                    pointCount = 0,
                    sales = 0,
                }
                daily[dayKey] = dayData
            end

            local rapValue = tonumber(point.RAP)
            local sales = tonumber(point.Count)

            dayData.rapTotal = dayData.rapTotal + rapValue
            dayData.pointCount = dayData.pointCount + 1
            dayData.sales = dayData.sales + sales
            totalSales = totalSales + sales
            rapTotal = rapTotal + rapValue
            rapPointCount = rapPointCount + 1
        end
    end

    if rapPointCount == 0 then
        SalesHistoryCache[cacheKey] = false
        return nil
    end

    local chartLabels = {}
    local chartValues = {}
    local chartSales = {}
    local dailyRows = {}

    for _, dayData in pairs(daily) do
        table.insert(dailyRows, dayData)
    end

    table.sort(dailyRows, function(left, right)
        return left.date.UnixTimestamp < right.date.UnixTimestamp
    end)

    local hasSalesDayOverThreshold = false

    for _, dayData in ipairs(dailyRows) do
        if dayData.sales > MIN_SALES_COUNT then
            hasSalesDayOverThreshold = true
        end

        table.insert(chartLabels, dayData.date:FormatUniversalTime("MMM D", "en-us"))
        table.insert(chartValues, math.round(dayData.rapTotal / dayData.pointCount))
        table.insert(chartSales, dayData.sales)
    end

    -- ============ PERBAIKAN DI SINI ============
    -- Hitung jumlah hari yang mencapai target sales
    local daysAboveThreshold = 0
    for _, dayData in pairs(daily) do
        if dayData.sales >= AUTO_BUY_MIN_DAILY_SALES then
            daysAboveThreshold = daysAboveThreshold + 1
        end
    end

    local chartConfig = {
        type = "line",
        data = {
            labels = chartLabels,
            datasets = {
                {
                    label = "Rata-rata RAP",
                    data = chartValues,
                    borderColor = "#2dd4a3",
                    backgroundColor = "rgba(45,212,163,0.12)",
                    fill = true,
                    tension = 0.25,
                    pointRadius = 3,
                    pointHoverRadius = 6,
                },
            },
        },
        options = {
            responsive = true,
            maintainAspectRatio = false,
            plugins = {
                title = {
                    display = true,
                    text = "Rata-rata RAP per Hari",
                },
                tooltip = {
                    callbacks = {
                        label = "function(context) { return 'RAP: ' + context.parsed.y + ' | Sales: ' + "
                            .. HttpService:JSONEncode(chartSales)
                            .. "[context.dataIndex]; }",
                    },
                },
            },
            scales = {
                y = {
                    beginAtZero = false,
                },
            },
        },
    }

    local chartUrl = "https://quickchart.io/chart?width=500&height=300&format=png&c="
        .. HttpService:UrlEncode(HttpService:JSONEncode(chartConfig))

    local result = {
        totalSales = totalSales,
        averageRap = math.round(rapTotal / rapPointCount),
        hasSalesDayOverThreshold = hasSalesDayOverThreshold,
        chartUrl = chartUrl,
        daysAboveThreshold = daysAboveThreshold,   -- <-- sekarang sudah terdefinisi
    }

    SalesHistoryCache[cacheKey] = result
    return result
end

--==================================================
-- AUTO-BUY (pakai method lama: BoothController:PurchaseListing)
--==================================================

-- Tracking item yang sering gagal
local failedItemTracker = {}
local FAILED_ITEM_LIMIT = 10

local function attemptPurchase(ownerId, listingId, itemName, price, maxPrice)
    if not AUTO_BUY_ENABLED then return false end
    if price > maxPrice then
        print("[AUTO-BUY] Harga terlalu tinggi:", itemName, price, ">", maxPrice)
        return false
    end

    if failedItemTracker[itemName] and failedItemTracker[itemName] >= FAILED_ITEM_LIMIT then
        print("[AUTO-BUY] Skip item (sering gagal):", itemName)
        return false
    end

    local numericOwnerId = tonumber(ownerId)
    local player = numericOwnerId and Players:GetPlayerByUserId(numericOwnerId) or nil
    local ownerArg = player or ownerId

    print("[AUTO-BUY] Mencoba beli:", itemName, "owner:", tostring(ownerArg), "listingId:", tostring(listingId))

    for attempt = 1, 10 do
        local success, result = pcall(function()
            return BoothController:PurchaseListing(ownerArg, listingId)
        end)

        local isSuccessful = false

        if success then
            if typeof(result) == "boolean" then
                isSuccessful = result
            elseif typeof(result) == "table" then
                if result.Success == true or result.success == true
                    or result.Ok == true or result.ok == true then
                    isSuccessful = true
                end
            elseif result == nil then
                isSuccessful = true
            end

            if isSuccessful then
                print("[AUTO-BUY] ✅ BERHASIL membeli", itemName, "seharga", price)
                return true
            else
                warn("[AUTO-BUY] ❌ Gagal (server reject) attempt "..attempt.." :", itemName, "| result:", tostring(result))
                if attempt < 5 then
                    task.wait(2 * attempt)
                end
            end
        else
            warn("[AUTO-BUY] ❌ Gagal (error) attempt "..attempt.." :", itemName, tostring(result))
            if attempt < 10 then
                task.wait(2 * attempt)
            end
        end
    end

    failedItemTracker[itemName] = (failedItemTracker[itemName] or 0) + 1
    print("[AUTO-BUY] Failed count untuk", itemName, ":", failedItemTracker[itemName])
    return false
end

--==================================================
-- HELPERS
--==================================================

local function dump(value, depth, visited)
    depth = depth or 0
    visited = visited or {}

    if depth > 4 then
        return "<max depth>"
    end

    if typeof(value) ~= "table" then
        return tostring(value)
    end

    if visited[value] then
        return "<circular>"
    end

    visited[value] = true

    local result = "{\n"

    for k, v in pairs(value) do
        result ..= string.rep("    ", depth + 1)
        result ..= "[" .. tostring(k) .. "] = "

        if typeof(v) == "table" then
            result ..= dump(v, depth + 1, visited)
        else
            result ..= tostring(v)
        end

        result ..= ",\n"
    end

    result ..= string.rep("    ", depth) .. "}"

    return result
end

local unresolvedListingLogged = false

local function getListingItemKey(listing)
    if typeof(listing) ~= "table" then
        return nil
    end

    local directKey =
        listing.ItemKey
        or listing.itemKey
        or listing.Key
        or listing.key
        or listing.ItemName
        or listing.itemName

    if directKey then
        return directKey
    end

    local nestedItem = listing.Item

    if nestedItem then
        local success, nestedKey =
            pcall(function()
                return nestedItem.Name
                    or nestedItem.name
                    or nestedItem.ItemName
                    or nestedItem.itemName
                    or nestedItem.ItemKey
                    or nestedItem.itemKey
            end)

        if success and nestedKey then
            return nestedKey
        end
    end

    if not unresolvedListingLogged and DEBUG then
        unresolvedListingLogged = true

        warn("[NO ITEM KEY] Listing shape:")
        print(dump(listing, 3))
    end

    return nil
end

--==================================================
-- RAP HELPERS
--==================================================

local function getFilteredItemKey(itemType, item)
    local success, result =
        pcall(function()
            return RAPController:GetFilteredItemKey(
                itemType,
                item
            )
        end)

    if not success then
        if DEBUG then
            warn("[ITEM KEY ERROR]", result)
        end

        return nil
    end

    return result
end

local function getRAP(itemType, itemKey)
    local success, result =
        pcall(function()
            return RAPController:GetRAPAsync(
                itemType,
                itemKey,
                true
            )
        end)

    if not success then
        if DEBUG then
            warn("[RAP ERROR]", result)
        end

        return nil
    end

    return result
end

local function getRAPTier(rap)
    for _, tier in ipairs(RAP_TIERS) do
        if rap >= tier.Min
            and rap < tier.Max then

            return tier.Name
        end
    end

    return nil
end

local function getUnderrapThreshold(tierName)
    return UNDERRAP_THRESHOLDS[tierName]
        or math.huge
end

--==================================================
-- OWNER
--==================================================

local function getOwnerInfo(ownerId)
    local numericOwnerId =
        tonumber(ownerId)

    if not numericOwnerId then
        return {
            username = tostring(ownerId),
            displayName = tostring(ownerId),
        }
    end

    local player =
        Players:GetPlayerByUserId(
            numericOwnerId
        )

    if player then
        return {
            username = player.Name,
            displayName = player.DisplayName,
        }
    end

    local success, result =
        pcall(function()
            return Players:GetNameFromUserIdAsync(
                numericOwnerId
            )
        end)

    if success then
        return {
            username = result,
            displayName = result,
        }
    end

    return {
        username = tostring(ownerId),
        displayName = tostring(ownerId),
    }
end

--==================================================
-- OWNER AVATAR
--==================================================

local function getOwnerAvatarUrl(ownerId)
    local numericOwnerId =
        tonumber(ownerId)

    if not numericOwnerId then
        return nil
    end

    local thumbnailApiUrl = string.format(
        "https://thumbnails.roblox.com/v1/users/avatar-headshot?userIds=%d&size=420x420&format=Png&isCircular=false",
        numericOwnerId
    )

    if REQUEST then
        local success, response =
            pcall(function()
                return REQUEST({
                    Url = thumbnailApiUrl,
                    Method = "GET",
                })
            end)

        if success
            and response
            and response.Body then

            local decodedSuccess, decoded =
                pcall(function()
                    return HttpService:JSONDecode(
                        response.Body
                    )
                end)

            if decodedSuccess
                and decoded
                and decoded.data
                and decoded.data[1]
                and decoded.data[1].imageUrl then

                return decoded.data[1].imageUrl
            end
        end
    end

    return string.format(
        "https://www.roblox.com/headshot-thumbnail/image?userId=%d&width=420&height=420&format=png",
        numericOwnerId
    )
end

--==================================================
-- OWNER PROFILE
--==================================================

local function getOwnerProfileUrl(ownerId)
    local numericOwnerId =
        tonumber(ownerId)

    if not numericOwnerId then
        return nil
    end

    return string.format(
        "https://www.roblox.com/users/%d/profile",
        numericOwnerId
    )
end

--==================================================
-- SERVER LINK
--==================================================

local function getServerLink()
    return string.format(
        "roblox://placeId=%s&gameInstanceId=%s",
        tostring(game.PlaceId),
        tostring(game.JobId)
    )
end


-- Adapters agar helper booth dari underfix memakai objek yang sudah dimuat di jas.txt.
local function _getBoothListings()
    return BoothListings
end

local _boothOwnerNameCache = {}
local function _f04D(userId)
    local key = tostring(userId)
    local cached = _boothOwnerNameCache[key]
    if cached and os.clock() - cached.At < 1800 then
        return cached.Name
    end
    local info = getOwnerInfo(userId)
    local name = info and (info.displayName or info.username) or tostring(userId)
    _boothOwnerNameCache[key] = { Name = name, At = os.clock() }
    return name
end

--// BOOTH CLAIM + MAP LOCATION LOOKUP (ATAS/BAWAH + RING + STUDS)
-- BoothListings menjadi sumber utama status claim. Posisi booth dicari secara
-- best-effort dari Workspace agar orang yang masuk lewat link Discord tidak perlu script.
local _boothLookupCache = {
JobId = game.JobId,
WorkspaceAt = 0,
WorkspaceDescendants = nil,
WorldByOwner = {},
ClaimByRecord = {},
SpawnReference = nil,
MapCenterReference = nil,
BoothLayoutAt = 0,
BoothLayout = nil,
}

local function _normalizeBoothText(value)
local normalized = string.lower(tostring(value or ""))
normalized = normalized:gsub("%s+", " ")
normalized = normalized:gsub("^%s+", ""):gsub("%s+$", "")
return normalized
end

local function _getBoothWorkspaceDescendants()
local now = os.clock()
if _boothLookupCache.JobId ~= game.JobId then
_boothLookupCache = {
JobId = game.JobId,
WorkspaceAt = 0,
WorkspaceDescendants = nil,
WorldByOwner = {},
ClaimByRecord = {},
SpawnReference = nil,
MapCenterReference = nil,
BoothLayoutAt = 0,
BoothLayout = nil,
}
end

if type(_boothLookupCache.WorkspaceDescendants) == "table"
and now - (tonumber(_boothLookupCache.WorkspaceAt) or 0) < 15
then
return _boothLookupCache.WorkspaceDescendants
end

local ok, descendants = pcall(function()
return Workspace:GetDescendants()
end)
if not ok or type(descendants) ~= "table" then
return {}
end

_boothLookupCache.WorkspaceDescendants = descendants
_boothLookupCache.WorkspaceAt = now
_boothLookupCache.WorldByOwner = {}
_boothLookupCache.SpawnReference = nil
_boothLookupCache.MapCenterReference = nil
_boothLookupCache.BoothLayoutAt = 0
_boothLookupCache.BoothLayout = nil
return descendants
end

local function _getBoothSpawnReference()
if _boothLookupCache.SpawnReference
and _boothLookupCache.SpawnReference.Parent
then
return _boothLookupCache.SpawnReference
end

for _, instance in ipairs(_getBoothWorkspaceDescendants()) do
if instance:IsA("SpawnLocation") then
_boothLookupCache.SpawnReference = instance
return instance
end
end
return nil
end

local function _getInstanceWorldPosition(instance)
if not instance then return nil end

if instance:IsA("BasePart") then
return instance.Position
end

if instance:IsA("Model") then
local ok, pivot = pcall(function()
return instance:GetPivot()
end)
if ok and pivot then
return pivot.Position
end
end

local ok, part = pcall(function()
return instance:FindFirstChildWhichIsA("BasePart", true)
end)
if ok and part then
return part.Position
end
return nil
end

local function _isBoothLikeName(name)
local normalized = _normalizeBoothText(name)
return normalized:find("booth", 1, true)
or normalized:find("stand", 1, true)
or normalized:find("stall", 1, true)
or normalized:find("plot", 1, true)
or normalized:find("shop", 1, true)
or normalized:find("kiosk", 1, true)
or normalized:find("vendor", 1, true)
end

local function _findBoothContainer(instance)
local current = instance
local fallbackModel
for _ = 1, 10 do
if not current or current == Workspace then break end

if current:IsA("Model") then
local playerCharacter = Players:GetPlayerFromCharacter(current)
if not playerCharacter and not fallbackModel then
fallbackModel = current
end
end

if _isBoothLikeName(current.Name) then
local characterOwner = current:IsA("Model")
and Players:GetPlayerFromCharacter(current)
or nil
if not characterOwner then
return current
end
end
current = current.Parent
end
return fallbackModel
end

local function _readBoothNumber(container)
if not container then return nil end

for _, attributeName in ipairs({
"BoothId", "BoothID", "BoothNumber", "PlotId", "PlotID",
"PlotNumber", "Slot", "SlotId", "SlotID", "Index", "Number",
}) do
local value = container:GetAttribute(attributeName)
if value ~= nil and tostring(value) ~= "" then
return tostring(value)
end
end

local name = tostring(container.Name or "")
local number = name:match("[Bb]ooth[%s_%-#]*(%d+)")
or name:match("[Ss]tand[%s_%-#]*(%d+)")
or name:match("[Pp]lot[%s_%-#]*(%d+)")
or name:match("[Ss]lot[%s_%-#]*(%d+)")
if number then return number end

local checked = 0
for _, descendant in ipairs(container:GetDescendants()) do
checked += 1
if checked > 100 then break end
if descendant:IsA("TextLabel")
or descendant:IsA("TextButton")
or descendant:IsA("TextBox")
then
local textValue = tostring(descendant.Text or "")
local textNumber = textValue:match("[Bb]ooth[%s_%-#]*(%d+)")
or textValue:match("[Ss]tand[%s_%-#]*(%d+)")
or textValue:match("[Pp]lot[%s_%-#]*(%d+)")
if textNumber then
return textNumber
end
end
end
return nil
end

local function _scoreBoothOwnerMatch(instance, ownerId, sellerName, displayName)
local numericOwnerId = tonumber(ownerId)
local ownerText = tostring(ownerId or "")
local normalizedSeller = _normalizeBoothText(sellerName)
local normalizedDisplay = _normalizeBoothText(displayName)
local bestScore = 0

local okAttributes, attributes = pcall(function()
return instance:GetAttributes()
end)
if okAttributes and type(attributes) == "table" then
for attributeName, attributeValue in pairs(attributes) do
local normalizedAttributeName = _normalizeBoothText(attributeName)
if normalizedAttributeName:find("owner", 1, true)
or normalizedAttributeName:find("user", 1, true)
or normalizedAttributeName:find("player", 1, true)
or normalizedAttributeName:find("claim", 1, true)
then
if numericOwnerId and tonumber(attributeValue) == numericOwnerId then
bestScore = math.max(bestScore, 160)
else
local normalizedValue = _normalizeBoothText(attributeValue)
if normalizedSeller ~= "" and normalizedValue == normalizedSeller then
bestScore = math.max(bestScore, 145)
elseif normalizedDisplay ~= "" and normalizedValue == normalizedDisplay then
bestScore = math.max(bestScore, 130)
end
end
end
end
end

if instance:IsA("ObjectValue") then
local value = instance.Value
if value and value:IsA("Player") and tonumber(value.UserId) == numericOwnerId then
bestScore = math.max(bestScore, 170)
end
elseif instance:IsA("IntValue")
or instance:IsA("NumberValue")
or instance:IsA("StringValue")
then
local value = instance.Value
if numericOwnerId and tonumber(value) == numericOwnerId then
bestScore = math.max(bestScore, 150)
else
local normalizedValue = _normalizeBoothText(value)
if normalizedSeller ~= "" and normalizedValue == normalizedSeller then
bestScore = math.max(bestScore, 135)
elseif normalizedDisplay ~= "" and normalizedValue == normalizedDisplay then
bestScore = math.max(bestScore, 120)
end
end
end

if instance:IsA("TextLabel")
or instance:IsA("TextButton")
or instance:IsA("TextBox")
then
local normalizedText = _normalizeBoothText(instance.Text)
if ownerText ~= "" and normalizedText == ownerText then
bestScore = math.max(bestScore, 145)
end
if normalizedSeller ~= "" then
if normalizedText == normalizedSeller
or normalizedText == "@" .. normalizedSeller
then
bestScore = math.max(bestScore, 135)
elseif normalizedText:find(normalizedSeller, 1, true) then
bestScore = math.max(bestScore, 90)
end
end
if normalizedDisplay ~= "" and normalizedText == normalizedDisplay then
bestScore = math.max(bestScore, 110)
end
end

local normalizedName = _normalizeBoothText(instance.Name)
if normalizedSeller ~= "" and normalizedName == normalizedSeller then
bestScore = math.max(bestScore, 100)
elseif ownerText ~= "" and normalizedName == ownerText then
bestScore = math.max(bestScore, 110)
end

return bestScore
end

local function _isUsableBoothContainer(container)
if not container or container == Workspace then
return false
end

-- Abaikan instance yang sudah dilepas dari Workspace (descendant cache bisa stale).
local isInWorkspace = false
pcall(function()
    isInWorkspace = container:IsDescendantOf(Workspace)
end)
if not isInWorkspace then
    return false
end

local normalizedName = _normalizeBoothText(container.Name)
if normalizedName == "workspace"
or normalizedName == "map"
or normalizedName == "world"
or normalizedName == "game"
then
return false
end

if container:IsA("Model") and Players:GetPlayerFromCharacter(container) then
return false
end

return _getInstanceWorldPosition(container) ~= nil
end

local function _getMapCenterReference()
if _boothLookupCache.MapCenterReference
and _boothLookupCache.MapCenterReference.Parent
then
return _boothLookupCache.MapCenterReference
end

local best
for _, instance in ipairs(_getBoothWorkspaceDescendants()) do
local normalizedName = _normalizeBoothText(instance.Name)
local score = 0

if normalizedName == "index" then
score = 200
elseif normalizedName:find("index", 1, true) then
score = 160
elseif normalizedName == "center" or normalizedName == "centre" then
score = 140
elseif normalizedName:find("plaza center", 1, true)
or normalizedName:find("plaza centre", 1, true)
then
score = 130
elseif normalizedName == "middle" then
score = 100
end

if score > 0 then
local position = _getInstanceWorldPosition(instance)
if position and (not best or score > best.Score) then
best = {
Instance = instance,
Position = position,
Score = score,
}
end
end
end

if best then
_boothLookupCache.MapCenterReference = best.Instance
return best.Instance
end

return nil
end

local function _collectBoothLayout()
local now = os.clock()
local cached = _boothLookupCache.BoothLayout
if type(cached) == "table"
and now - (tonumber(_boothLookupCache.BoothLayoutAt) or 0) < 15
then
return cached
end

local positions = {}
local seenContainers = setmetatable({}, { __mode = "k" })
for _, instance in ipairs(_getBoothWorkspaceDescendants()) do
if _isBoothLikeName(instance.Name) then
local container = _findBoothContainer(instance)
if _isUsableBoothContainer(container) and not seenContainers[container] then
seenContainers[container] = true
local position = _getInstanceWorldPosition(container)
if position then
table.insert(positions, position)
end
end
end
end

local centerReference = _getMapCenterReference()
local centerPosition = _getInstanceWorldPosition(centerReference)

-- Fallback: rata-rata posisi semua booth biasanya berada dekat pusat arena.
if not centerPosition and #positions >= 4 then
local total = Vector3.zero
for _, position in ipairs(positions) do
total += position
end
centerPosition = total / #positions
end

local radii = {}
if centerPosition then
for _, position in ipairs(positions) do
table.insert(radii, (position - centerPosition).Magnitude)
end
table.sort(radii)
end

local ringThreshold
if #radii >= 6 then
local bestGap = 0
local bestIndex
-- Abaikan gap paling ujung agar satu object nyasar tidak menentukan batas ring.
local firstIndex = math.max(2, math.floor(#radii * 0.20))
local lastIndex = math.min(#radii - 1, math.ceil(#radii * 0.80))
for index = firstIndex, lastIndex do
local gap = radii[index + 1] - radii[index]
if gap > bestGap then
bestGap = gap
bestIndex = index
end
end
if bestIndex and bestGap >= 4 then
ringThreshold = (radii[bestIndex] + radii[bestIndex + 1]) / 2
end
end

-- Fallback kedua: gunakan jarak pusat ke spawn sebagai skala arena.
if not ringThreshold and centerPosition then
local spawnReference = _getBoothSpawnReference()
if spawnReference then
local centerToSpawn = (spawnReference.Position - centerPosition).Magnitude
if centerToSpawn > 0 then
ringThreshold = centerToSpawn * 0.58
end
end
end

-- Fallback terakhir: median radius seluruh booth yang terlihat.
if not ringThreshold and #radii > 0 then
local middle = math.floor((#radii + 1) / 2)
ringThreshold = radii[middle]
end

local layout = {
CenterPosition = centerPosition,
RingThreshold = ringThreshold,
BoothPositions = positions,
}
_boothLookupCache.BoothLayout = layout
_boothLookupCache.BoothLayoutAt = now
return layout
end

local function _formatBoothMapPosition(position)
local spawnReference = _getBoothSpawnReference()
if not spawnReference or not position then
return nil, nil, nil
end

-- Arah dibuat mengikuti tampilan map saat spawn:
-- depan spawn = Atas, belakang spawn = Bawah.
local relative = spawnReference.CFrame:PointToObjectSpace(position)
local horizontal
local vertical

if math.abs(relative.X) >= 8 then
horizontal = relative.X > 0 and "Kanan" or "Kiri"
end
if math.abs(relative.Z) >= 8 then
vertical = relative.Z < 0 and "Atas" or "Bawah"
end

local mapDirection
if vertical and horizontal then
mapDirection = vertical .. "-" .. horizontal
else
mapDirection = vertical or horizontal or "Tengah"
end

local distance = math.floor((position - spawnReference.Position).Magnitude + 0.5)

local ringName
local layout = _collectBoothLayout()
if layout.CenterPosition and tonumber(layout.RingThreshold) then
local radius = (position - layout.CenterPosition).Magnitude
ringName = radius <= layout.RingThreshold and "Ring Dalam" or "Ring Luar"
end

local offsetX = math.floor(relative.X + 0.5)
local offsetZ = math.floor(relative.Z + 0.5)

return mapDirection, distance, ringName, offsetX, offsetZ
end

local function _findSellerBoothWorld(ownerId, sellerName)
local cacheKey = tostring(ownerId)
local cached = _boothLookupCache.WorldByOwner[cacheKey]
if type(cached) == "table"
    and cached.Info
    and os.clock() - (tonumber(cached.At) or 0) < 3
then
    return cached.Info
end

local displayName = _f04D(tonumber(ownerId))
local best
for _, instance in ipairs(_getBoothWorkspaceDescendants()) do
    local score = _scoreBoothOwnerMatch(
        instance,
        ownerId,
        sellerName,
        displayName
    )

    if score > 0 then
        local container = _findBoothContainer(instance)
        -- Klaim hanya boleh diverifikasi dari container booth/stand/plot,
        -- bukan Model umum yang kebetulan memuat nama seller.
        if _isUsableBoothContainer(container)
            and _isBoothLikeName(container.Name)
        then
            local position = _getInstanceWorldPosition(container)
            if position then
                score += 30

                -- Tolak kecocokan lemah seperti username yang hanya muncul
                -- sebagai bagian dari teks UI lain. Perlu identitas yang kuat.
                if score >= 140 and (not best or score > best.Score) then
                    best = {
                        Container = container,
                        Position = position,
                        Score = score,
                    }
                end
            end
        end
    end
end

local result
if best then
    local boothNumber = _readBoothNumber(best.Container)
    local direction, distance, ringName, offsetX, offsetZ =
        _formatBoothMapPosition(best.Position)
    local parts = {}

    -- Webhook location sengaja ringkas: ring, arah, dan jarak dari spawn.
    if ringName then table.insert(parts, ringName) end
    if direction then table.insert(parts, direction) end
    if distance then
        table.insert(parts, tostring(distance) .. " studs dari spawn")
    end

    result = {
        Found = true,
        VerifiedOwnerMatch = true,
        Location = #parts > 0
            and table.concat(parts, " • ")
            or "Lokasi booth tidak terdeteksi",
        Distance = distance,
        Direction = direction,
        Ring = ringName,
        BoothNumber = boothNumber,
        OffsetX = offsetX,
        OffsetZ = offsetZ,
        WorldX = best.Position.X,
        WorldY = best.Position.Y,
        WorldZ = best.Position.Z,
        MatchScore = best.Score,
    }
else
    result = {
        Found = false,
        VerifiedOwnerMatch = false,
        Location = "Lokasi booth tidak terdeteksi",
        Distance = nil,
        Direction = nil,
        Ring = nil,
        BoothNumber = nil,
        OffsetX = nil,
        OffsetZ = nil,
        WorldX = nil,
        WorldY = nil,
        WorldZ = nil,
        MatchScore = 0,
    }
end

_boothLookupCache.WorldByOwner[cacheKey] = {
    At = os.clock(),
    Info = result,
}
return result
end

local function _findOwnerBoothTable(snapshot, ownerId)
if type(snapshot) ~= "table" then return nil end
return snapshot[ownerId]
or snapshot[tostring(ownerId)]
or snapshot[tonumber(ownerId)]
end

local function _isSameBoothListing(listing, record)
if type(listing) ~= "table" then return false end
if record.ItemType and tostring(listing.Type) ~= tostring(record.ItemType) then
return false
end
if record.RawItemName
and tostring(listing.ItemName) ~= tostring(record.RawItemName)
then
return false
end
if tonumber(record.ItemPrice)
and tonumber(listing.Price) ~= tonumber(record.ItemPrice)
then
return false
end
return true
end

local function _getSellerBoothInfo(record, sellerName)
local recordCacheKey = table.concat({
tostring(game.JobId),
tostring(record.OwnerId),
tostring(record.ItemType),
tostring(record.RawItemName),
tostring(record.ItemPrice),
}, "|")
local cached = _boothLookupCache.ClaimByRecord[recordCacheKey]
if cached and os.clock() - cached.At < 1.5 then
return cached.Info
end

-- Entry BoothListings saja tidak cukup untuk menyatakan booth diklaim:
-- data listing dapat tertinggal saat booth sudah dilepas. Status Claimed
-- harus didukung oleh container booth fisik dengan owner yang cocok kuat.
local claimed = false
local listingActive = false
local ownerEntryExists = false
local snapshotRead = false
local statusText = "No"

local boothListings = _getBoothListings()
if boothListings then
    local ok, snapshot = pcall(function()
        return boothListings:Get()
    end)

    if ok and type(snapshot) == "table" then
        snapshotRead = true
        local booth = _findOwnerBoothTable(snapshot, record.OwnerId)
        ownerEntryExists = type(booth) == "table"

        if ownerEntryExists then
            for _, listing in pairs(booth) do
                if _isSameBoothListing(listing, record) then
                    listingActive = true
                    break
                end
            end
        end
    end
end

local worldInfo = {
    Found = false,
    VerifiedOwnerMatch = false,
    Location = "Booth belum di-claim",
    Distance = nil,
    Direction = nil,
    Ring = nil,
}

if snapshotRead and ownerEntryExists then
    worldInfo = _findSellerBoothWorld(record.OwnerId, sellerName)
end

claimed = snapshotRead
    and ownerEntryExists
    and worldInfo.VerifiedOwnerMatch == true
statusText = claimed and "Yes" or "No"

if DEBUG then
    print(
        "[BOOTH CLAIM]",
        "owner =", tostring(record.OwnerId),
        "listing entry =", ownerEntryExists,
        "world owner verified =", worldInfo.VerifiedOwnerMatch == true,
        "match score =", tostring(worldInfo.MatchScore or 0),
        "status =", statusText
    )
end

if not claimed then
    -- Jangan tampilkan lokasi hasil pencocokan lemah/stale saat tidak terverifikasi.
    worldInfo = {
        Found = false,
        VerifiedOwnerMatch = false,
        Location = "Booth belum di-claim",
        Distance = nil,
        Direction = nil,
        Ring = nil,
    }
end

local info = {
Claimed = claimed,
ListingActive = listingActive,
Status = statusText,
Location = worldInfo.Location,
LocationFound = worldInfo.Found,
BoothNumber = worldInfo.BoothNumber,
Distance = worldInfo.Distance,
Direction = worldInfo.Direction,
Ring = worldInfo.Ring,
OffsetX = worldInfo.OffsetX,
OffsetZ = worldInfo.OffsetZ,
WorldX = worldInfo.WorldX,
WorldY = worldInfo.WorldY,
WorldZ = worldInfo.WorldZ,
}
_boothLookupCache.ClaimByRecord[recordCacheKey] = {
At = os.clock(),
Info = info,
}
return info
end

-- Interface ini sengaja mempertahankan bentuk return yang dipakai inspectListing.
local function buildBoothIndex()
    return {}
end

local function getBoothMetadata(ownerId, listing, _boothsByOwnerId)
    local itemData = type(listing) == "table" and listing.Item or nil
    local rawName = type(listing) == "table" and (
        listing.ItemName or listing.itemName or listing.Name
        or (type(itemData) == "table" and (itemData.Name or itemData.ItemName))
    ) or nil

    local record = {
        OwnerId = ownerId,
        ItemType = type(listing) == "table" and (
            listing.ItemType or listing.itemType or listing.Type or listing.type
        ) or nil,
        RawItemName = rawName,
        ItemPrice = type(listing) == "table" and (listing.Price or listing.price) or nil,
    }

    local boothInfo = _getSellerBoothInfo(
        record,
        _f04D(ownerId)
    )

    return {
        claimed = boothInfo and boothInfo.Claimed == true or false,
        listingActive = boothInfo and boothInfo.ListingActive == true or false,
        location = boothInfo and boothInfo.Location or "Lokasi booth tidak tersedia",
        locationFound = boothInfo and boothInfo.LocationFound == true or false,
    }
end

--==================================================
-- COUNT LISTINGS
--==================================================

local function countListings(data)
    local count = 0

    if typeof(data) ~= "table" then
        return count
    end

    for _, listings in pairs(data) do
        if typeof(listings) == "table" then
            for _ in pairs(listings) do
                count += 1
            end
        end
    end

    return count
end

--==================================================
-- LOAD BOOTH DATA
--==================================================

local function getListingSnapshotSignature(data)
    local signatures = {}

    if typeof(data) ~= "table" then
        return ""
    end

    for ownerId, listings in pairs(data) do
        if typeof(listings) == "table" then
            for listingId, listing in pairs(listings) do
                local itemKey = typeof(listing) == "table"
                    and (listing.ItemKey or listing.itemKey or listing.Key or listing.key)
                    or ""
                local itemType = typeof(listing) == "table"
                    and (listing.ItemType or listing.itemType or listing.Type or listing.type)
                    or ""
                local itemPrice = typeof(listing) == "table"
                    and (listing.Price or listing.price)
                    or ""
                local itemName = typeof(listing) == "table"
                    and (listing.ItemName or listing.itemName or listing.Name)
                    or ""

                table.insert(signatures, table.concat({
                    tostring(ownerId),
                    tostring(listingId),
                    tostring(itemKey),
                    tostring(itemType),
                    tostring(itemPrice),
                    tostring(itemName),
                }, "\31"))
            end
        end
    end

    table.sort(signatures)
    return table.concat(signatures, "\30")
end

local function getLoadedBoothData()
    task.wait(BOOTH_LOAD_DELAY_SECONDS)

    local deadline = os.clock() + BOOTH_LOAD_TIMEOUT_SECONDS
    local lastData
    local bestData
    local bestCount = -1
    local previousSignature
    local stableReads = 0

    repeat
        local success, data = pcall(function()
            return BoothListings:Get({})
        end)

        if success and typeof(data) == "table" then
            lastData = data
            local currentCount = countListings(data)

            if currentCount >= bestCount then
                bestCount = currentCount
                bestData = data
            end

            local signature = getListingSnapshotSignature(data)
            if signature == previousSignature then
                stableReads += 1
            else
                stableReads = 1
                previousSignature = signature
            end

            if currentCount > 0 and stableReads >= BOOTH_LOAD_STABLE_READS then
                return data, currentCount, true
            end
        elseif not success and DEBUG then
            warn("[Scanner] Booth data belum siap:", data)
        end

        task.wait(BOOTH_LOAD_POLL_SECONDS)
    until os.clock() >= deadline

    -- Bila jumlah listing masih berubah sampai timeout, pilih snapshot terbesar
    -- yang sempat diterima agar listing yang terlambat direplikasi tidak mudah hilang.
    if bestData then
        return bestData, bestCount, false
    end

    return lastData, countListings(lastData), false
end


--==================================================
-- EMOTE DISPLAY NAME
--==================================================

local function getEmoteDisplayName(itemName)
    if not itemName then
        return nil
    end

    local emote =
        EmotesFolder:FindFirstChild(
            tostring(itemName)
        )

    if not emote then
        if DEBUG then
            warn(
                "[EMOTE NOT FOUND]",
                tostring(itemName)
            )
        end

        return nil
    end

    local emoteName =
        emote:GetAttribute("EmoteName")

    if typeof(emoteName) == "string"
        and emoteName ~= "" then

        return emoteName
    end

    return emote.Name
end

--==================================================
-- SWORD IMAGE
--==================================================
-- Contoh hasil model:
--
-- Dual Astral Vanguard.1 | MeshPart
-- MeshId:
-- rbxassetid://443853663
--
-- TextureID:
-- rbxassetid://443853675
--
-- TextureID akan dipakai sebagai gambar.
--==================================================

local SwordImageCache = {}

local function assetIdFromString(value)
    if typeof(value) ~= "string" then
        return nil
    end

    local id =
        string.match(
            value,
            "rbxassetid://(%d+)"
        )

    if id then
        return id
    end

    id =
        string.match(
            value,
            "[?&]id=(%d+)"
        )

    if id then
        return id
    end

    id =
        string.match(
            value,
            "(%d+)"
        )

    return id
end


-- Icon utama mengikuti underfix.lua: baca ItemInfo[itemType][itemName].Icon,
-- lalu ubah asset id menjadi URL thumbnail Roblox untuk Discord.
local function getItemInfoIconAssetId(itemType, itemName, itemKey)
    if type(ItemInfo) ~= "table" or not itemType then return nil end

    local itemTable = ItemInfo[itemType]
    if type(itemTable) ~= "table" then
        local wantedType = string.lower(tostring(itemType))
        for typeName, entries in pairs(ItemInfo) do
            if string.lower(tostring(typeName)) == wantedType and type(entries) == "table" then
                itemTable = entries
                break
            end
        end
    end
    if type(itemTable) ~= "table" then return nil end

    local info = itemName and itemTable[itemName] or nil
    if type(info) ~= "table" and type(itemKey) == "string" then
        info = itemTable[itemKey]
    end

    if type(info) ~= "table" and itemName then
        local wantedName = string.lower(tostring(itemName))
        wantedName = wantedName:gsub("%s*%(finisher%)$", ""):gsub("%s*%(mount%)$", "")
        for entryName, entryInfo in pairs(itemTable) do
            if type(entryInfo) == "table" then
                local candidateName = string.lower(tostring(entryInfo.Name or entryName))
                candidateName = candidateName:gsub("%s*%(finisher%)$", ""):gsub("%s*%(mount%)$", "")
                if candidateName == wantedName then
                    info = entryInfo
                    break
                end
            end
        end
    end

    if type(info) ~= "table" then return nil end
    local icon = info.Icon
    if type(icon) == "number" then
        return tostring(math.floor(icon))
    end
    return assetIdFromString(tostring(icon or ""))
end

local function getAssetThumbnailUrl(assetId)
    if not assetId or not REQUEST then
        return nil
    end

    local url = string.format(
        "https://thumbnails.roblox.com/v1/assets?assetIds=%s&size=420x420&format=Png&isCircular=false",
        tostring(assetId)
    )

    local success, response =
        pcall(function()
            return REQUEST({
                Url = url,
                Method = "GET",
            })
        end)

    if not success
        or not response
        or not response.Body then

        if DEBUG then
            warn(
                "[ITEM IMAGE] Thumbnail request failed:",
                tostring(assetId),
                response
            )
        end

        return nil
    end

    local decodeSuccess, data =
        pcall(function()
            return HttpService:JSONDecode(
                response.Body
            )
        end)

    if decodeSuccess
        and data
        and data.data
        and data.data[1]
        and typeof(data.data[1].imageUrl) == "string"
        and data.data[1].imageUrl ~= "" then

        return data.data[1].imageUrl
    end

    if DEBUG then
        warn(
            "[ITEM IMAGE] Thumbnail URL missing:",
            tostring(assetId),
            tostring(response.StatusCode),
            tostring(response.Body)
        )
    end

    return nil
end

local function getItemImageUrl(itemType, itemKey, itemName)

    if not itemType or not itemKey then
        return nil
    end

    local cacheKey =
        tostring(itemType)
        .. ":"
        .. tostring(itemKey)

    if SwordImageCache[cacheKey] ~= nil then
        return SwordImageCache[cacheKey]
    end

    local iconAssetId = getItemInfoIconAssetId(itemType, itemName, itemKey)
    if iconAssetId then
        local iconUrl = getAssetThumbnailUrl(iconAssetId)
        if iconUrl then
            SwordImageCache[cacheKey] = iconUrl
            return iconUrl
        end
    end

    local collections = {
        Sword = {"Swords"},
        Emote = {"Emotes", "Emote"},
        Explosion = {
            "Explosions",
            "Explosion",
            "Effects",
            "Effect",
            "Particles",
        },
    }

    local imageInstance
    local collectionNames = collections[itemType] or {}

    for _, collectionName in ipairs(collectionNames) do
        local success, instance =
            pcall(function()
                return ReplicatedInstances:GetInstance(
                    collectionName,
                    tostring(itemKey)
                )
            end)

        if success and instance then
            imageInstance = instance
            break
        elseif DEBUG and not success then
            warn(
                "[ITEM IMAGE] GetInstance failed:",
                itemType,
                collectionName,
                tostring(itemKey),
                instance
            )
        end
    end

    if not imageInstance and itemType == "Emote" then
        imageInstance = EmotesFolder:FindFirstChild(
            tostring(itemKey)
        )
    end

    if not imageInstance then
        if DEBUG then
            warn(
                "[ITEM IMAGE] Instance not found:",
                itemType,
                tostring(itemKey)
            )
        end

        SwordImageCache[cacheKey] = false
        return nil
    end

    local iconId = nil
local textureId = nil

--==================================================
-- SEARCH ATTRIBUTES
--==================================================

for attributeName, attributeValue in pairs(
    imageInstance:GetAttributes()
) do
    local normalizedName = string.lower(
        tostring(attributeName)
    )

    if string.find(normalizedName, "icon")
        or string.find(normalizedName, "image")
        or string.find(normalizedName, "thumbnail") then

        iconId =
            iconId
            or assetIdFromString(attributeValue)
    end
end

--==================================================
-- SEARCH IMAGE VALUES
--==================================================

for _, obj in ipairs(
    imageInstance:GetDescendants()
) do

    -- IMPORTANT:
    -- Jangan membaca SurfaceAppearance.ColorMap.
    -- Property tersebut membutuhkan Plugin capability.

    if obj:IsA("StringValue") then

        local normalizedName =
            string.lower(obj.Name)

        if string.find(normalizedName, "icon")
            or string.find(normalizedName, "image")
            or string.find(normalizedName, "thumbnail") then

            iconId =
                iconId
                or assetIdFromString(obj.Value)
        end

    elseif obj:IsA("ImageLabel")
        or obj:IsA("ImageButton") then

        iconId =
            iconId
            or assetIdFromString(obj.Image)
    end
end

if DEBUG and iconId then
    print(
        "[ITEM IMAGE] Appearance assets:",
        cacheKey,
        "Icon:",
        tostring(iconId)
    )
end

    --==================================================
    -- SEARCH MESH PARTS
    --==================================================

    for _, obj in ipairs(
        imageInstance:GetDescendants()
    ) do

        if obj:IsA("MeshPart") then

            local meshValue = obj.MeshId
            local textureValue = obj.TextureID

            textureId =
                textureId
                or assetIdFromString(textureValue)

            if textureId then

                if DEBUG then
                    print(
                        "[ITEM IMAGE]",
                        cacheKey,
                        "MeshPart:",
                        obj.Name,
                        "MeshId:",
                        meshValue,
                        "TextureID:",
                        textureValue
                    )
                end

                break
            end
        end
    end

    if not textureId then
        for _, obj in ipairs(imageInstance:GetDescendants()) do
            if obj:IsA("SpecialMesh") then
                textureId = assetIdFromString(obj.TextureId)

                if textureId then
                    break
                end
            end
        end
    end

    --==================================================
    -- SEARCH SPECIAL MESH
    --==================================================

    --==================================================
    -- FALLBACK: DECAL / TEXTURE
    --==================================================

    if not textureId then

        for _, obj in ipairs(
            imageInstance:GetDescendants()
        ) do

            if obj:IsA("Decal")
                or obj:IsA("Texture") then

                local value =
                    obj.Texture

                local id =
                    assetIdFromString(value)

                if id then

                    textureId = id

                    if DEBUG then
                        print(
                            "[ITEM IMAGE]",
                            cacheKey,
                            "Texture:",
                            obj.Name,
                            "Asset:",
                            value
                        )
                    end

                    break
                end
            end
        end
    end

    local imageAssetId =
    iconId
    or textureId

    if not imageAssetId then

        if DEBUG then
            warn(
                "[ITEM IMAGE] No image asset found:",
                itemType,
                tostring(itemKey)
            )
        end

        SwordImageCache[cacheKey] = false
        return nil
    end

    --==================================================
    -- ROBLOX THUMBNAILS API
    --==================================================

    local imageUrl =
        getAssetThumbnailUrl(imageAssetId)

    if not imageUrl then
        SwordImageCache[cacheKey] = false
        return nil
    end

    SwordImageCache[cacheKey] = imageUrl

    if DEBUG then
        print(
            "[ITEM IMAGE URL]",
            itemType,
            tostring(itemKey),
            "=>",
            imageUrl
        )
    end

    return imageUrl
end

--==================================================
-- CUSTOM ITEM CHECK
--==================================================

local function normalizeItemName(itemName)
    return string.lower(
        string.gsub(
            tostring(itemName),
            "%s+",
            " "
        )
    )
end


--==================================================
-- DYNAMIC BOOST REGISTRY + RAP HISTORY DETECTOR
--==================================================
local DYNAMIC_BOOST_REGISTRY_FILE = DYNAMIC_BOOST_CONFIG.RegistryFile
local dynamicBoostEnvironment = globalEnvironment

local DynamicBoostHistoryCache = dynamicBoostEnvironment.__UNDERAP_BOOST_HISTORY_CACHE
if type(DynamicBoostHistoryCache) ~= "table" then
    DynamicBoostHistoryCache = {}
    dynamicBoostEnvironment.__UNDERAP_BOOST_HISTORY_CACHE = DynamicBoostHistoryCache
end

local DynamicBoostRegistry = dynamicBoostEnvironment.__UNDERAP_BOOST_REGISTRY
if type(DynamicBoostRegistry) ~= "table" then
    DynamicBoostRegistry = {}
end

local function normalizeBoostName(name)
    local value = string.lower(tostring(name or "Unknown"))
    value = value:gsub("%s+", " ")
    return value:gsub("^%s+", ""):gsub("%s+$", "")
end

local function normalizeBoostBaseName(name)
    local value = normalizeBoostName(name)
    value = value:gsub("%s*%(finisher%)$", "")
    value = value:gsub("%s+finisher$", "")
    value = value:gsub("%s*%(mount%)$", "")
    return value
end

local function hasBoostVariant(name)
    return normalizeBoostName(name) ~= normalizeBoostBaseName(name)
end

local function getBoostRegistryKey(itemType, itemName)
    return string.lower(tostring(itemType or "Unknown")) .. ":" .. normalizeBoostName(itemName)
end

local function matchesBoostConfig(configList, itemType, rawName, displayName)
    if type(configList) ~= "table" then return false end

    local normalizedType = string.lower(tostring(itemType or "Unknown"))
    local exactNames = {}
    local baseNames = {}
    for _, candidate in pairs({ displayName, rawName }) do
        if candidate ~= nil then
            exactNames[normalizeBoostName(candidate)] = true
            baseNames[normalizeBoostBaseName(candidate)] = true
        end
    end

    for configuredName, enabled in pairs(configList) do
        if enabled then
            local configuredText = tostring(configuredName)
            local configuredType, configuredItemName = configuredText:match("^([^:]+):(.*)$")
            local nameToCheck = configuredItemName or configuredText
            local typeMatches = configuredType == nil
                or string.lower(tostring(configuredType)) == normalizedType

            if typeMatches and nameToCheck ~= "" then
                if hasBoostVariant(nameToCheck) then
                    if exactNames[normalizeBoostName(nameToCheck)] then return true end
                elseif baseNames[normalizeBoostBaseName(nameToCheck)] then
                    return true
                end
            end
        end
    end
    return false
end

local function isBoostWhitelisted(itemType, rawName, displayName)
    return matchesBoostConfig(DYNAMIC_BOOST_CONFIG.Whitelist, itemType, rawName, displayName)
end

local function isForceBoost(itemType, rawName, displayName)
    return matchesBoostConfig(DYNAMIC_BOOST_CONFIG.ForceBoost, itemType, rawName, displayName)
end

local function normalizeDynamicHistory(rawHistory)
    local grouped = {}
    if type(rawHistory) ~= "table" then return {} end

    for _, entry in pairs(rawHistory) do
        if type(entry) == "table" then
            local rap = tonumber(entry.RAP)
            local sales = tonumber(entry.Count) or 0
            local date = entry.Date
            local timestamp

            if typeof(date) == "DateTime" then
                local utc = date:ToUniversalTime()
                timestamp = DateTime.fromUniversalTime(utc.Year, utc.Month, utc.Day).UnixTimestamp
            elseif type(date) == "number" then
                local utc = DateTime.fromUnixTimestamp(date):ToUniversalTime()
                timestamp = DateTime.fromUniversalTime(utc.Year, utc.Month, utc.Day).UnixTimestamp
            elseif type(date) == "table" and tonumber(date.UnixTimestamp) then
                local utc = DateTime.fromUnixTimestamp(tonumber(date.UnixTimestamp)):ToUniversalTime()
                timestamp = DateTime.fromUniversalTime(utc.Year, utc.Month, utc.Day).UnixTimestamp
            end

            if rap and rap > 0 and timestamp then
                local day = grouped[timestamp]
                if not day then
                    day = { RAPTotal = 0, Entries = 0, Count = 0 }
                    grouped[timestamp] = day
                end
                day.RAPTotal += rap
                day.Entries += 1
                day.Count += sales
            end
        end
    end

    local daily = {}
    for timestamp, day in pairs(grouped) do
        table.insert(daily, {
            Timestamp = timestamp,
            RAP = day.RAPTotal / math.max(day.Entries, 1),
            Count = day.Count,
        })
    end
    table.sort(daily, function(a, b) return a.Timestamp < b.Timestamp end)
    return daily
end

local function copyIgnoreAttributesPreservingVariants(sourceIgnore)
    if type(sourceIgnore) ~= "table" then return nil end
    local copied = {}
    for key, value in pairs(sourceIgnore) do
        if type(key) == "number" then
            local name = string.lower(tostring(value or ""))
            if name ~= "finisher" and name ~= "accessory" then
                table.insert(copied, value)
            end
        else
            local name = string.lower(tostring(key))
            if name ~= "finisher" and name ~= "accessory" then
                copied[key] = value
            end
        end
    end
    return copied
end

local function encodeDynamicItemKey(itemKey)
    local ok, encoded = pcall(function()
        return HttpService:JSONEncode(itemKey)
    end)
    return ok and encoded or tostring(itemKey)
end

local function buildDynamicHistoryKeys(itemType, itemData, fallbackKey)
    local keys = {}
    local seen = {}

    local function addKey(itemKey)
        if itemKey == nil then return end
        local encoded = encodeDynamicItemKey(itemKey)
        if not seen[encoded] then
            seen[encoded] = true
            table.insert(keys, itemKey)
        end
    end

    local isVariant = type(itemData) == "table"
        and (itemData.Finisher == true or itemData.Accessory == true)

    if type(itemData) == "table" and Inventory then
        local variantIgnore = copyIgnoreAttributesPreservingVariants(
            RAPController and RAPController._IGNORE_ATTRIBUTES
        )
        if variantIgnore then
            local ok, key = pcall(function()
                return Inventory:ItemToKey(itemType, itemData, variantIgnore)
            end)
            if ok then addKey(key) end
        end

        local fullOk, fullKey = pcall(function()
            return Inventory:ItemToKey(itemType, itemData)
        end)
        if fullOk then addKey(fullKey) end

        if not isVariant then
            local oldOk, oldKey = pcall(function()
                return Inventory:ItemToKey(
                    itemType,
                    itemData,
                    RAPController and RAPController._IGNORE_ATTRIBUTES
                )
            end)
            if oldOk then addKey(oldKey) end
        end
    end

    addKey(fallbackKey)
    if #keys == 0 and type(itemData) == "table" then
        local ok, key = pcall(function()
            return getFilteredItemKey(itemType, itemData)
        end)
        if ok then addKey(key) end
    end

    return keys
end

local function getDynamicBoostHistory(itemType, itemData, fallbackKey)
    if not RAPHistoryRequest then
        return nil, "RequestRAPHistory tidak ditemukan"
    end

    local itemKeys = buildDynamicHistoryKeys(itemType, itemData, fallbackKey)
    if #itemKeys == 0 then
        return nil, "Tidak bisa membuat ItemKey untuk RAP history"
    end

    local days = math.max(tonumber(DYNAMIC_BOOST_CONFIG.HistoryDays) or 30, 7)
    local cacheTTL = math.max(tonumber(DYNAMIC_BOOST_CONFIG.CacheTTL) or 0, 0)
    local endDate = DateTime.now()
    local startDate = DateTime.fromUnixTimestamp(endDate.UnixTimestamp - days * 86400)
    local lastError = "RAP history tidak tersedia"

    for _, itemKey in ipairs(itemKeys) do
        local cacheKey = "dynamic-boost-v2:" .. tostring(itemType) .. ":"
            .. encodeDynamicItemKey(itemKey) .. ":" .. tostring(days)
        local cached = DynamicBoostHistoryCache[cacheKey]
        if type(cached) == "table"
            and type(cached.history) == "table"
            and os.clock() - (tonumber(cached.at) or 0) < cacheTTL then
            return cached.history
        end

        local callOk, serverOk, rawHistory
        for attempt = 1, 2 do
            callOk, serverOk, rawHistory = pcall(function()
                return RAPHistoryRequest:InvokeServer(itemType, itemKey, startDate, endDate)
            end)
            if callOk and serverOk and type(rawHistory) == "table" then break end
            if attempt < 2 then task.wait(0.15) end
        end

        if callOk and serverOk and type(rawHistory) == "table" then
            local history = normalizeDynamicHistory(rawHistory)
            DynamicBoostHistoryCache[cacheKey] = {
                history = history,
                at = os.clock(),
            }
            return history
        end

        lastError = not callOk and tostring(serverOk)
            or "Server tidak mengembalikan RAP history"
    end

    return nil, lastError
end

local function median(values)
    if #values == 0 then return 0 end
    local sorted = table.clone(values)
    table.sort(sorted)
    local middle = math.floor(#sorted / 2)
    if #sorted % 2 == 0 then
        return (sorted[middle] + sorted[middle + 1]) / 2
    end
    return sorted[middle + 1]
end

local function analyzeDynamicBoost(history, currentRAP)
    if type(history) ~= "table" or #history == 0 then
        return false, 0, "History RAP kosong", nil
    end

    local recentDays = math.max(tonumber(DYNAMIC_BOOST_CONFIG.RecentDays) or 7, 1)
    local minimumStableDays = math.max(
        tonumber(DYNAMIC_BOOST_CONFIG.MinimumStableDays) or 5,
        2
    )
    local nowUTC = DateTime.now():ToUniversalTime()
    local today = DateTime.fromUniversalTime(nowUTC.Year, nowUTC.Month, nowUTC.Day).UnixTimestamp
    local recentStart = today - (recentDays - 1) * 86400

    local recentEntries = {}
    local baselineValues = {}
    for _, entry in ipairs(history) do
        local timestamp = tonumber(entry.Timestamp)
        local rap = tonumber(entry.RAP) or 0
        if timestamp and rap > 0 then
            if timestamp >= recentStart then
                table.insert(recentEntries, {
                    Timestamp = timestamp,
                    RAP = rap,
                    Count = tonumber(entry.Count) or 0,
                })
            else
                table.insert(baselineValues, rap)
            end
        end
    end
    table.sort(recentEntries, function(a, b) return a.Timestamp < b.Timestamp end)

    local liveRAP = tonumber(currentRAP) or 0
    local recentValues = {}
    local recentSales = 0
    for _, entry in ipairs(recentEntries) do
        table.insert(recentValues, tonumber(entry.RAP) or 0)
        recentSales += tonumber(entry.Count) or 0
    end

    local historySpanDays = 0
    if #history > 0 then
        local firstTimestamp = tonumber(history[1].Timestamp) or today
        local lastTimestamp = tonumber(history[#history].Timestamp) or today
        historySpanDays = math.max(1, math.floor((lastTimestamp - firstTimestamp) / 86400) + 1)
    end

    local recentSpanDays = 0
    if #recentEntries > 0 then
        recentSpanDays = math.max(
            1,
            math.floor((recentEntries[#recentEntries].Timestamp - recentEntries[1].Timestamp) / 86400) + 1
        )
    end

    local isNewItem = historySpanDays <= (tonumber(DYNAMIC_BOOST_CONFIG.NewItemWindowDays) or 10)

    if #recentValues < minimumStableDays then
        local baseline = median(baselineValues)
        local recentMedian = median(recentValues)
        local minimum = math.huge
        local peak = liveRAP
        for _, rap in ipairs(recentValues) do
            minimum = math.min(minimum, rap)
            peak = math.max(peak, rap)
        end
        if minimum == math.huge then minimum = 0 end
        local reference = baseline > 0 and baseline or minimum
        local boostPercent = reference > 0
            and math.max(0, ((peak - reference) / reference) * 100)
            or 0
        local reason = string.format(
            "Item baru/belum stabil: hanya %d titik RAP dalam %d hari terakhir",
            #recentValues,
            recentDays
        )
        return true, math.floor(boostPercent + 0.5), reason, {
            BaselineRAP = math.floor(reference),
            RecentRAP = math.floor(recentMedian),
            PeakRAP = math.floor(peak),
            BoostPercent = math.floor(boostPercent + 0.5),
            RecentSales = recentSales,
            HistorySpanDays = historySpanDays,
            RecentPoints = #recentValues,
            RecentSpanDays = recentSpanDays,
            Stable = false,
            IsNewItem = isNewItem,
            History = history,
        }
    end

    local baselineRAP = median(baselineValues)
    local recentRAP = median(recentValues)
    if baselineRAP <= 0 then baselineRAP = recentRAP end

    local minimumRAP = math.huge
    local maximumRAP = 0
    for _, rap in ipairs(recentValues) do
        minimumRAP = math.min(minimumRAP, rap)
        maximumRAP = math.max(maximumRAP, rap)
    end
    if minimumRAP == math.huge then minimumRAP = 0 end

    local referenceRAP = #baselineValues > 0 and baselineRAP or minimumRAP
    local peakRAP = math.max(maximumRAP, liveRAP)
    local boostPercent = referenceRAP > 0
        and math.max(0, ((peakRAP - referenceRAP) / referenceRAP) * 100)
        or 0

    local rangeRatio = recentRAP > 0 and ((maximumRAP - minimumRAP) / recentRAP) or 0
    local totalChangeRatio = recentValues[1] > 0
        and ((recentValues[#recentValues] - recentValues[1]) / recentValues[1])
        or 0

    local downMoves = 0
    local meaningfulMoves = 0
    local absoluteMoveTotal = 0
    local maxSingleMove = 0
    for index = 2, #recentValues do
        local previous = recentValues[index - 1]
        local current = recentValues[index]
        if previous > 0 then
            local move = (current - previous) / previous
            local absoluteMove = math.abs(move)
            absoluteMoveTotal += absoluteMove
            maxSingleMove = math.max(maxSingleMove, absoluteMove)
            if absoluteMove >= 0.02 then
                meaningfulMoves += 1
                if move < 0 then downMoves += 1 end
            end
        end
    end

    local transitionCount = math.max(#recentValues - 1, 1)
    local averageMove = absoluteMoveTotal / transitionCount
    local downShare = meaningfulMoves > 0 and (downMoves / meaningfulMoves) or 0

    local stableRangeLimit = (tonumber(DYNAMIC_BOOST_CONFIG.StableRangePercent) or 15) / 100
    local stableAverageMoveLimit = (tonumber(DYNAMIC_BOOST_CONFIG.StableAverageMovePercent) or 8) / 100
    local stableDriftLimit = (tonumber(DYNAMIC_BOOST_CONFIG.StableDriftPercent) or 10) / 100
    local declineLimit = (tonumber(DYNAMIC_BOOST_CONFIG.DeclinePercent) or 10) / 100
    local declineMoveShare = tonumber(DYNAMIC_BOOST_CONFIG.DeclineMoveShare) or 0.60
    local unstableRangeLimit = (tonumber(DYNAMIC_BOOST_CONFIG.UnstableRangePercent) or 25) / 100
    local unstableAverageMoveLimit = (tonumber(DYNAMIC_BOOST_CONFIG.UnstableAverageMovePercent) or 12) / 100
    local unstableSingleMoveLimit = (tonumber(DYNAMIC_BOOST_CONFIG.UnstableSingleMovePercent) or 20) / 100

    local stable = rangeRatio <= stableRangeLimit
        and averageMove <= stableAverageMoveLimit
        and math.abs(totalChangeRatio) <= stableDriftLimit
    local declining = totalChangeRatio <= -declineLimit and downShare >= declineMoveShare
    local unstable = rangeRatio >= unstableRangeLimit
        or averageMove >= unstableAverageMoveLimit
        or maxSingleMove >= unstableSingleMoveLimit

    local boosted
    if stable then
        boosted = false
    elseif isNewItem then
        boosted = true
    else
        boosted = declining or unstable
    end

    local reason
    if stable then
        reason = string.format(
            "RAP stabil: rentang %.1f%%, rata-rata perubahan %.1f%%, drift %.1f%%",
            rangeRatio * 100,
            averageMove * 100,
            totalChangeRatio * 100
        )
    else
        local reasons = {}
        if isNewItem then
            table.insert(reasons, string.format("Item baru: history sekitar %d hari", historySpanDays))
        end
        if declining then
            table.insert(reasons, string.format(
                "RAP turun %.1f%%; %.0f%% perpindahan bergerak turun",
                math.abs(totalChangeRatio) * 100,
                downShare * 100
            ))
        end
        if unstable then
            table.insert(reasons, string.format(
                "RAP tidak stabil: rentang %.1f%%, rata-rata %.1f%%, perubahan terbesar %.1f%%",
                rangeRatio * 100,
                averageMove * 100,
                maxSingleMove * 100
            ))
        end
        if #reasons == 0 then
            table.insert(reasons, "Pergerakan RAP belum stabil")
        end
        reason = table.concat(reasons, " | ")
    end

    local metrics = {
        BaselineRAP = math.floor(referenceRAP),
        RecentRAP = math.floor(recentRAP),
        PeakRAP = math.floor(peakRAP),
        BoostPercent = math.floor(boostPercent + 0.5),
        RecentSales = recentSales,
        HistorySpanDays = historySpanDays,
        RecentPoints = #recentValues,
        RecentSpanDays = recentSpanDays,
        RangeRatio = rangeRatio,
        AverageMove = averageMove,
        MaxSingleMove = maxSingleMove,
        TotalChangeRatio = totalChangeRatio,
        DownShare = downShare,
        Stable = stable,
        Declining = declining,
        Unstable = unstable,
        IsNewItem = isNewItem,
        History = history,
    }
    return boosted, math.floor(boostPercent + 0.5), reason, metrics
end

local function saveDynamicBoostRegistry()
    dynamicBoostEnvironment.__UNDERAP_BOOST_REGISTRY = DynamicBoostRegistry
    if not writefile then return false end
    local ok, encoded = pcall(function()
        return HttpService:JSONEncode(DynamicBoostRegistry)
    end)
    if not ok then
        warn("[DYNAMIC BOOST] Gagal encode registry:", encoded)
        return false
    end
    local writeOk, writeError = pcall(function()
        writefile(DYNAMIC_BOOST_REGISTRY_FILE, encoded)
    end)
    if not writeOk then
        warn("[DYNAMIC BOOST] Gagal menyimpan registry:", writeError)
    end
    return writeOk
end

local function loadDynamicBoostRegistry()
    if not (isfile and readfile) then
        dynamicBoostEnvironment.__UNDERAP_BOOST_REGISTRY = DynamicBoostRegistry
        return
    end
    local existsOk, exists = pcall(function()
        return isfile(DYNAMIC_BOOST_REGISTRY_FILE)
    end)
    if not existsOk or not exists then
        dynamicBoostEnvironment.__UNDERAP_BOOST_REGISTRY = DynamicBoostRegistry
        return
    end

    local readOk, raw = pcall(function()
        return readfile(DYNAMIC_BOOST_REGISTRY_FILE)
    end)
    if readOk and type(raw) == "string" then
        local decodeOk, decoded = pcall(function()
            return HttpService:JSONDecode(raw)
        end)
        if decodeOk and type(decoded) == "table" then
            for storedKey, entry in pairs(decoded) do
                if type(entry) == "table" and entry.Boosted ~= false then
                    local itemType = tostring(entry.Type or tostring(storedKey):match("^([^:]+):") or "Unknown")
                    local itemName = tostring(entry.Name or tostring(storedKey):match("^[^:]+:(.*)$") or storedKey)
                    DynamicBoostRegistry[getBoostRegistryKey(itemType, itemName)] = {
                        Boosted = true,
                        Type = itemType,
                        Name = itemName,
                        DetectedAt = tonumber(entry.DetectedAt) or os.time(),
                        LastDetectedAt = tonumber(entry.LastDetectedAt) or os.time(),
                        BoostPercent = tonumber(entry.BoostPercent) or 0,
                        PeakBoostPercent = tonumber(entry.PeakBoostPercent) or tonumber(entry.BoostPercent) or 0,
                        Reason = tostring(entry.Reason or "Status boost tersimpan"),
                    }
                elseif entry == true then
                    local itemType, itemName = tostring(storedKey):match("^([^:]+):(.*)$")
                    if itemType and itemName then
                        DynamicBoostRegistry[getBoostRegistryKey(itemType, itemName)] = {
                            Boosted = true,
                            Type = itemType,
                            Name = itemName,
                            DetectedAt = os.time(),
                            LastDetectedAt = os.time(),
                            BoostPercent = 0,
                            PeakBoostPercent = 0,
                            Reason = "Registry lama",
                        }
                    end
                end
            end
        elseif not decodeOk then
            warn("[DYNAMIC BOOST] Registry JSON tidak valid; cache memory tetap dipakai.")
        end
    end
    dynamicBoostEnvironment.__UNDERAP_BOOST_REGISTRY = DynamicBoostRegistry
end

loadDynamicBoostRegistry()

-- Whitelist selalu menjadi prioritas dan membersihkan status boost lama yang tersimpan.
local removedWhitelistedBoost = false
for registryKey, entry in pairs(DynamicBoostRegistry) do
    if type(entry) == "table"
        and isBoostWhitelisted(entry.Type, entry.Name, entry.Name) then
        DynamicBoostRegistry[registryKey] = nil
        removedWhitelistedBoost = true
    end
end
if removedWhitelistedBoost then
    saveDynamicBoostRegistry()
end

local function getDynamicBoostStatus(
    itemType,
    rawItemName,
    displayItemName,
    itemData,
    fallbackItemKey,
    currentRAP,
    shouldInspectHistory
)
    local itemName = displayItemName or rawItemName or "Unknown"
    local registryKey = getBoostRegistryKey(itemType, itemName)
    local rawRegistryKey = rawItemName and getBoostRegistryKey(itemType, rawItemName) or nil
    local registryEntry = DynamicBoostRegistry[registryKey]
        or (rawRegistryKey and DynamicBoostRegistry[rawRegistryKey] or nil)
    if registryEntry and rawRegistryKey ~= registryKey and not DynamicBoostRegistry[registryKey] then
        DynamicBoostRegistry[registryKey] = registryEntry
        DynamicBoostRegistry[rawRegistryKey] = nil
        saveDynamicBoostRegistry()
    end

    if isBoostWhitelisted(itemType, rawItemName, displayItemName) then
        local removed = false
        for storedKey, entry in pairs(DynamicBoostRegistry) do
            if type(entry) == "table"
                and isBoostWhitelisted(entry.Type, entry.Name, entry.Name) then
                DynamicBoostRegistry[storedKey] = nil
                removed = true
            end
        end
        if removed then saveDynamicBoostRegistry() end
        return false, 0, nil, nil
    end

    if isForceBoost(itemType, rawItemName, displayItemName) then
        local now = os.time()
        local old = registryEntry
        local forcedEntry = {
            Boosted = true,
            Type = tostring(itemType),
            Name = tostring(itemName),
            DetectedAt = old and old.DetectedAt or now,
            LastDetectedAt = now,
            BoostPercent = tonumber(old and old.BoostPercent) or 0,
            PeakBoostPercent = tonumber(old and old.PeakBoostPercent)
                or tonumber(old and old.BoostPercent) or 0,
            Reason = "Item dipaksa masuk Boost melalui ForceBoost",
        }
        DynamicBoostRegistry[registryKey] = forcedEntry
        if not old then saveDynamicBoostRegistry() end
        return true, forcedEntry.BoostPercent, forcedEntry.Reason, nil
    end

    if not shouldInspectHistory and not registryEntry then
        return false, 0, nil, nil
    end

    local history, historyError = getDynamicBoostHistory(
        itemType,
        itemData,
        fallbackItemKey
    )
    if not history then
        if registryEntry then
            return true,
                tonumber(registryEntry.BoostPercent) or 0,
                tostring(registryEntry.Reason or "Status boost tersimpan"),
                nil
        end
        if DEBUG then
            warn("[DYNAMIC BOOST] History gagal:", itemName, historyError)
        end
        return false, 0, nil, nil
    end

    local boosted, boostPercent, reason, metrics = analyzeDynamicBoost(history, currentRAP)
    if boosted then
        local now = os.time()
        local old = registryEntry
        DynamicBoostRegistry[registryKey] = {
            Boosted = true,
            Type = tostring(itemType),
            Name = tostring(itemName),
            DetectedAt = old and old.DetectedAt or now,
            LastDetectedAt = now,
            BoostPercent = tonumber(boostPercent) or 0,
            PeakBoostPercent = math.max(
                tonumber(old and old.PeakBoostPercent) or tonumber(old and old.BoostPercent) or 0,
                tonumber(boostPercent) or 0
            ),
            Reason = tostring(reason or "Boost terdeteksi dari RAP history"),
        }
        if not old
            or old.BoostPercent ~= boostPercent
            or old.Reason ~= reason then
            saveDynamicBoostRegistry()
        end
        return true, boostPercent, reason, metrics
    end

    if registryEntry then
        DynamicBoostRegistry[registryKey] = nil
        saveDynamicBoostRegistry()
        print("[DYNAMIC BOOST] Status kembali normal:", itemName)
    end
    return false, 0, reason, metrics
end


local function getNukeLimit(itemType, itemName)
    if not itemType or not itemName then
        return nil
    end

    -- Semua item di NUKE_ITEMS hanya berlaku untuk Sword
    if itemType ~= "Sword" then
        return nil
    end

    local limit = NUKE_ITEMS[itemName]

    if typeof(limit) == "number" then
        return limit
    end

    return nil
end

--==================================================
-- COLORS
--==================================================

local function getTierColor(tierName)
    local colors = {
        LOW = 16776960,
        MID = 16744448,
        HIGH = 16711935,
        ["100K+"] = 16711680,

        BOOSTED = 65535,
        NUKE = 16711680,
        DEEP_UNDERRAP = 16753920,
    }

    return colors[tierName]
        or 65280
end

--==================================================
-- ITEM DETAILS (Finisher / Mount / Dual)
--==================================================

local ItemDetailsCache = {}

local function getItemDetails(itemType, itemKey)
    if not itemType or not itemKey then
        return { isFinisher = false, hasMount = false, hasAccessory = false }
    end

    local cacheKey = tostring(itemType) .. ":" .. tostring(itemKey)
    if ItemDetailsCache[cacheKey] then
        return ItemDetailsCache[cacheKey]
    end

    local details = { isFinisher = false, hasMount = false, hasAccessory = false, isDual = false }

    -- Deteksi Dual dari nama key
    if string.find(string.lower(tostring(itemKey)), "dual") then
        details.isDual = true
    end

    -- Inspect instance
    local instance
    pcall(function()
        if itemType == "Sword" then
            instance = ReplicatedInstances:GetInstance("Swords", tostring(itemKey))
        elseif itemType == "Emote" then
            instance = EmotesFolder:FindFirstChild(tostring(itemKey))
        end
    end)

    if instance then
        -- Cek attributes
        pcall(function()
            for attrName, attrValue in pairs(instance:GetAttributes()) do
                local n = string.lower(tostring(attrName))
                if string.find(n, "finisher") and attrValue then
                    details.isFinisher = true
                end
                if string.find(n, "mount") and attrValue then
                    details.hasMount = true
                end
                if string.find(n, "accessory") and attrValue then
                    details.hasAccessory = true
                end
                if string.find(n, "dual") and attrValue then
                    details.isDual = true
                end
            end
        end)

        -- Cek children/descendants
        pcall(function()
            for _, child in ipairs(instance:GetDescendants()) do
                local n = string.lower(tostring(child.Name))
                if string.find(n, "finisher") then
                    details.isFinisher = true
                end
                if string.find(n, "mount") then
                    details.hasMount = true
                end
                if string.find(n, "accessory") then
                    details.hasAccessory = true
                end
            end
        end)
    end

    ItemDetailsCache[cacheKey] = details
    return details
end

-- Helper: format angka pakai koma
local function formatNumber(n)
    local num = tonumber(n)
    if not num then return tostring(n) end
    local str = tostring(math.floor(num))
    local result = ""
    local count = 0
    for i = #str, 1, -1 do
        result = string.sub(str, i, i) .. result
        count = count + 1
        if count % 3 == 0 and i > 1 then
            result = "," .. result
        end
    end
    return result
end

--==================================================
-- WEBHOOK (versi compact dengan emoji token)
--==================================================

--==================================================
-- KIRIM MELALUI CLOUDFLARE RELAY KE RUTE YANG DIPILIH
--==================================================
local function sendOneWebhook(route, payload, label, itemName)
    if type(route) ~= "string" or route == "" then
        warn("[WEBHOOK RELAY] Route kosong untuk", label, "|", tostring(itemName))
        return false
    end

    local accessKey = RELAY_ACCESS_KEY or globalEnvironment.__UNDERAP_RELAY_ACCESS_KEY
    if not isValidRelayAccessKey(accessKey) then
        warn("[WEBHOOK RELAY] Access Key belum tersedia untuk", label, "|", tostring(itemName))
        return false
    end

    if not REQUEST then
        warn("[WEBHOOK RELAY] Request function tidak tersedia.")
        return false
    end

    local requestBody = {
        route = route,
        payload = payload,
    }
    local response = safeRequest({
        Url = RELAY_ENDPOINT,
        Method = "POST",
        Headers = {
            ["Content-Type"] = "application/json",
            ["Authorization"] = "Bearer " .. accessKey,
        },
        Body = HttpService:JSONEncode(requestBody),
    }, 3)

    if not response then
        warn("[WEBHOOK RELAY] No response", label, "|", tostring(itemName))
        return false
    end

    local status = tonumber(response.StatusCode or response.StatusCodeValue or response.Status)
    local responseBody = getResponseBody(response)
    local decodedResponse
    if type(responseBody) == "string" and responseBody ~= "" then
        local decodeOk, decoded = pcall(function()
            return HttpService:JSONDecode(responseBody)
        end)
        if decodeOk then decodedResponse = decoded end
    end

    if (status and status >= 400) or response.Success == false
        or (type(decodedResponse) == "table" and decodedResponse.ok == false) then
        local detail = type(decodedResponse) == "table" and decodedResponse.error or responseBody
        warn("[WEBHOOK RELAY] Gagal", status or "unknown", label, "|", tostring(itemName), ":", tostring(detail))
        return false
    end

    return true
end

local function sendWebhook(webhookType, ownerId, listing)
    local server1Route = "SERVER1/" .. tostring(webhookType)
    local server2Route = "SERVER2/" .. tostring(webhookType)

    if not RELAY_ENDPOINT or RELAY_ENDPOINT == "" then
        warn("[WEBHOOK RELAY] Endpoint belum dikonfigurasi:", webhookType)
        return false
    end

    if not REQUEST then
        warn("[WEBHOOK RELAY] Request function tidak tersedia.")
        return false
    end

    -- ====== BUILD PAYLOAD (sama untuk kedua server) ======
    local ownerInfo = getOwnerInfo(ownerId)
    local ownerAvatarUrl = getOwnerAvatarUrl(ownerId)
    local ownerProfileUrl = getOwnerProfileUrl(ownerId)
    local itemImageUrl = getItemImageUrl(listing.itemType, listing.itemKey, listing.itemName)

    -- PENTING: label varian harus berasal dari listing yang sedang discan,
    -- bukan template sword di getItemDetails() (template bisa punya child/metadata
    -- Finisher/Mount walaupun listing yang dijual adalah varian normal).
    local sourceItem = typeof(listing.Item) == "table" and listing.Item or listing
    local function listingFlag(flagName)
        return sourceItem[flagName] == true
    end
    local listingType = string.lower(tostring(
        sourceItem.Type or sourceItem.ItemType or listing.itemType or ""
    ))

    local isListingFinisher = listing.isFinisher == true
        or listingFlag("Finisher")
    local isListingMount = listing.isMount == true
        or listingFlag("Mount")
        or listingType == "mount"
    local isListingAccessory = listing.isAccessory == true
        or listingFlag("Accessory")
        or listingType == "accessory"

    local tags = {}
    if isListingFinisher then table.insert(tags, "Finisher") end
    -- Accessory juga ditampilkan sebagai Mount sesuai permintaan.
    if isListingMount or isListingAccessory then
        table.insert(tags, "Mount")
    end

    local itemDisplay = "**" .. tostring(listing.itemName) .. "**"
    if #tags > 0 then
        itemDisplay = itemDisplay .. " **(" .. table.concat(tags, ", ") .. ")**"
    end
    if listing.itemType then
        itemDisplay = itemDisplay .. "\n**(" .. tostring(listing.itemType) .. ")**"
    end

    local boothStatusText = listing.boothClaimed and "✅ Claimed" or "❌ Unclaim"
    local boothLocationText = listing.boothClaimed
        and tostring(listing.boothLocation or "Lokasi booth tidak terdeteksi")
        or "-"

    local diffText = string.format("%s (%.0f%%)",
        formatNumber(listing.profit), listing.discount)

    local serverShort = string.format(
        "roblox://placeId=%s&gameInstanceId=%s",
        tostring(game.PlaceId), tostring(game.JobId)
    )

    local fields = {
        { name = "Seller", value = tostring(ownerInfo.displayName) .. "\n( " .. tostring(ownerId) .. " )", inline = true },
        { name = "Item Name", value = itemDisplay, inline = true },
        { name = "Price", value = "<:token:1551478922242162708> " .. formatNumber(listing.price), inline = true },
        { name = "Current RAP", value = "📊 " .. formatNumber(listing.rap), inline = true },
        { name = "Profit", value = "🔻 " .. diffText, inline = true },
        { name = "Booth Status", value = boothStatusText, inline = true },
        { name = "Booth Location", value = boothLocationText, inline = false },
        { name = "Link Server", value = serverShort, inline = false },
    }

    if listing.salesHistory then
        table.insert(fields, {
            name = "📈 Sales Trend (last " .. SALES_HISTORY_DAYS .. " days)",
            value = string.format("Avg RAP: **%s** | Total Sales: **%s**",
                formatNumber(listing.salesHistory.averageRap),
                formatNumber(listing.salesHistory.totalSales)),
            inline = false,
        })
    end

    if webhookType == "BOOSTED" then
        if listing.boostPercent ~= nil then
            table.insert(fields, {
                name = "Boost Percent",
                value = string.format("+%.0f%%", tonumber(listing.boostPercent) or 0),
                inline = true,
            })
        end
        if listing.boostReason and listing.boostReason ~= "" then
            table.insert(fields, {
                name = "Boost Reason",
                value = tostring(listing.boostReason),
                inline = false,
            })
        end
    end

    if ownerProfileUrl then
        table.insert(fields, { name = "Seller Profile", value = ownerProfileUrl, inline = false })
    end

    local embed = {
        title = "🚨 Under RAP Scanner",
        color = getTierColor(webhookType),
        fields = fields,
        timestamp = DateTime.now():ToIsoDate(),
        footer = {
            text = "Type: " .. tostring(webhookType) ..
                   " | Seller ID: " .. tostring(ownerId),
        },
    }

    if itemImageUrl then
        embed.thumbnail = { url = itemImageUrl }
    elseif ownerAvatarUrl then
        embed.thumbnail = { url = ownerAvatarUrl }
    end

    local SCANNER_AVATAR = "https://cdn.discordapp.com/attachments/1457719933348876399/1551496854670282813/1785800458495.jpg?ex=6ab22f8b&is=6ab0de0b&hm=dce44efe43a59bd268d55fec80fc9a3d9d02a9386f43c8a40b24d485dd1e9a9d"

    local payload = {
        username = tostring(ownerInfo.displayName or ownerInfo.username or "Under RAP Scanner"),
        avatar_url = ownerAvatarUrl or SCANNER_AVATAR,
        embeds = { embed },
    }

    -- ====== KIRIM KE SERVER 1 (LANGSUNG) ======
    local ok1 = sendOneWebhook(server1Route, payload, server1Route, listing.itemName)

        -- ====== KIRIM KE SERVER 2 (DELAY) ======
    if ENABLE_SERVER2_WEBHOOK then
        local itemLabel = listing.itemName
        local wt = webhookType

        task.delay(SECOND_WEBHOOK_DELAY, function()
            pcall(function()
                sendOneWebhook(server2Route, payload, server2Route, itemLabel)
            end)
        end)
    end

    return ok1
end

--==================================================
-- AUTO-BUY WEBHOOK NOTIFICATION
--==================================================

local function sendAutoBuyWebhook(
    itemName, itemType, itemKey, price, rap, profit, discount, ownerId,
    boothClaimed, boothLocation, boothListingActive
)
    local server1Route = "SERVER1/AUTO_BUY"
    local server2Route = "SERVER2/AUTO_BUY"

    if not RELAY_ENDPOINT or RELAY_ENDPOINT == "" then
        warn("[AUTO-BUY WEBHOOK] Cloudflare Relay endpoint belum dikonfigurasi.")
        return false
    end

    if not REQUEST then
        warn("[AUTO-BUY WEBHOOK] Request function tidak tersedia.")
        return false
    end

    -- Dapatkan info akun pembeli (player yang menjalankan script)
local lp = LocalPlayer or Players.LocalPlayer

if not lp then
    warn("[AUTO-BUY WEBHOOK] LocalPlayer nil, skip webhook.")
    return false
end

local buyerName = lp.Name or "Unknown"
local buyerDisplayName = lp.DisplayName or buyerName
local buyerAvatarUrl = getOwnerAvatarUrl(lp.UserId)

    -- Dapatkan info penjual (ownerId)
    local ownerInfo = getOwnerInfo(ownerId)
    local ownerProfileUrl = getOwnerProfileUrl(ownerId)
    local itemImageUrl = getItemImageUrl(itemType, itemKey, itemName)

    local embed = {
        title = "🛒 AUTO-BUY SUCCESS",
        color = 0x00ff00,  -- hijau
        fields = {
            {
                name = "Buyer",
                value = string.format("`%s` (%s)", buyerDisplayName, buyerName),
                inline = true,
            },
            {
                name = "Item",
                value = string.format("`%s`", itemName),
                inline = true,
            },
            {
                name = "Type",
                value = string.format("`%s`", itemType or "Unknown"),
                inline = true,
            },
            {
                name = "Price",
                value = string.format("`%s`", price),
                inline = true,
            },
            {
                name = "RAP",
                value = string.format("`%s`", rap),
                inline = true,
            },
            {
                name = "Profit",
                value = string.format("`%s` (%.0f%%)", profit, discount or 0),
                inline = true,
            },
            {
                name = "Seller",
                value = string.format("`%s`", ownerInfo.displayName or ownerInfo.username),
                inline = true,
            },
            {
                name = "Booth Status",
                value = boothClaimed and "✅ Claimed" or "❌ Unclaim",
                inline = true,
            },
            {
                name = "Booth Location",
                value = boothClaimed
                    and tostring(boothLocation or "Lokasi booth tidak terdeteksi")
                    or "-",
                inline = false,
            },
        },
        footer = {
            text = "Seller ID: " .. tostring(ownerId),
        },
        timestamp = DateTime.now():ToIsoDate(),
    }

        -- Server Link (tempat auto-buy terjadi)
    table.insert(embed.fields, {
        name = "Server Link",
        value = getServerLink(),
        inline = false,
    })

    if ownerProfileUrl then
        table.insert(embed.fields, {
            name = "Seller Profile",
            value = ownerProfileUrl,
            inline = false,
        })
    end

    -- Thumbnail item
    if itemImageUrl then
        embed.thumbnail = {
            url = itemImageUrl,
        }
    end

    -- Jika buyerAvatarUrl valid, pakai sebagai avatar webhook
    local payload = {
        username = buyerDisplayName .. " ",
        avatar_url = buyerAvatarUrl,  -- sudah dipastikan HTTP/HTTPS
        embeds = { embed },
    }

        -- ====== KIRIM KE SERVER 1 (LANGSUNG) ======
    local ok1 = sendOneWebhook(server1Route, payload, server1Route, itemName)

    -- ====== KIRIM KE SERVER 2 (DELAY) ======
    if ENABLE_SERVER2_WEBHOOK then
        local itemLabel = itemName
        task.delay(SECOND_WEBHOOK_DELAY, function()
            pcall(function()
                sendOneWebhook(server2Route, payload, server2Route, itemLabel)
            end)
        end)
    end

    if ok1 and DEBUG then
        print("[AUTO-BUY WEBHOOK] Sent S1:", itemName)
    end

    return ok1
end

--==================================================
-- LISTING PARSER (dimodifikasi untuk SALES HISTORY)
--==================================================

local function inspectListing(
    ownerId,
    listingId,
    listing,
    boothsByOwnerId
)

    if typeof(listing) ~= "table" then
        return
    end

    -- Skip harga rendah
    local price = listing.Price or listing.price
    if price and price < 50 then return end

    --==================================================
    -- RAW ITEM KEY
    --==================================================

    local itemKey =
        getListingItemKey(listing)

    --==================================================
    -- ITEM TYPE
    --==================================================

    local itemType =
        listing.ItemType
        or listing.itemType
        or listing.Type
        or listing.type
        or listing.Category
        or listing.category

    --==================================================
    -- PRICE
    --==================================================

    local price =
        listing.Price
        or listing.price

    if DEBUG then

        print(
            "[LISTING]",
            "Owner =",
            ownerId,
            "Listing =",
            listingId,
            "ItemType =",
            itemType,
            "ItemKey =",
            itemKey,
            "Price =",
            price
        )
    end

    if not itemKey or not price then
        return
    end

    if not itemType then

        if DEBUG then
            warn(
                "[NO ITEM TYPE]",
                itemKey
            )
        end

        return
    end

    --==================================================
    -- DISPLAY NAME
    --==================================================

    local displayName

    if itemType == "Emote" then

        displayName =
            getEmoteDisplayName(
                itemKey
            )

        if displayName
            and DEBUG then

            print(
                "[EMOTE NAME]",
                tostring(itemKey),
                "=>",
                tostring(displayName)
            )
        end

    else

        if typeof(listing.DisplayName)
            == "string" then

            displayName =
                listing.DisplayName

        elseif typeof(
            listing.ItemDisplayName
        ) == "string" then

            displayName =
                listing.ItemDisplayName

        elseif typeof(
            listing.ItemName
        ) == "string" then

            displayName =
                listing.ItemName

        elseif typeof(
            listing.itemName
        ) == "string" then

            displayName =
                listing.itemName

        elseif typeof(
            listing.Item
        ) == "table" then

            if typeof(
                listing.Item.DisplayName
            ) == "string" then

                displayName =
                    listing.Item.DisplayName

            elseif typeof(
                listing.Item.Display
            ) == "string" then

                displayName =
                    listing.Item.Display
            end
        end
    end

    local itemName =
        displayName
        or itemKey
    
    local boothMetadata = getBoothMetadata(
        ownerId,
        listing,
        boothsByOwnerId
    )

    --==================================================
    -- RAP KEY
    --==================================================

    local rapKey = itemKey

    if typeof(listing.Item) == "table" then

        local filteredKey =
            getFilteredItemKey(
                itemType,
                listing.Item
            )

        if filteredKey then
            rapKey = filteredKey
        end
    end

    if DEBUG then

        print(
            "[RAP KEY]",
            tostring(itemName),
            "=>",
            tostring(rapKey)
        )
    end

    if not rapKey then

        warn(
            "[NO RAP KEY]",
            itemName
        )

        return
    end

    --==================================================
    -- GET RAP
    --==================================================

    local rap =
        getRAP(
            itemType,
            rapKey
        )

    if not rap then

        if DEBUG then

            warn(
                "[NO RAP]",
                itemName,
                "|",
                itemType,
                "|",
                rapKey
            )
        end

        return
    end

    --==================================================
    -- DISCOUNT
    --==================================================

    local discount =
        ((rap - price) / rap)
        * 100

    local tierName =
        getRAPTier(rap)

    if not tierName then

        if DEBUG then

            print(
                "[SKIP] RAP tidak masuk tier:",
                rap,
                itemName
            )
        end

        return
    end

    --==================================================
    -- SPECIAL CHECK
    --==================================================

    local nukeLimit = getNukeLimit(itemType, itemName)

    local isNuke =
        nukeLimit ~= nil
        and price <= nukeLimit

    local isUnderrap =
        price < rap
        and discount >=
            getUnderrapThreshold(
                tierName
            )

    local rawItemName = typeof(listing.Item) == "table"
        and (listing.Item.Name or listing.Item.ItemName)
        or listing.ItemName
        or listing.itemName
        or itemName

    local boosted, boostPercent, boostReason, boostMetrics =
        getDynamicBoostStatus(
            itemType,
            rawItemName,
            itemName,
            typeof(listing.Item) == "table" and listing.Item or nil,
            rapKey or itemKey,
            rap,
            isUnderrap or isNuke
        )

    -- Nuke tetap menjadi klasifikasi prioritas seperti pada underfix.lua.
    if isNuke then
        boosted = false
        boostPercent = 0
        boostReason = nil
        boostMetrics = nil
    end

    -- Cek AUTO_BUY_LIST secara case-insensitive agar konsisten
    -- dengan pencocokan di bagian auto-buy.
    local inAutoBuyList = findAutoBuyGap(itemName) ~= nil
        or findAutoBuyGap(rapKey) ~= nil

    --==================================================
    -- SALES HISTORY — SKIP kalau item ada di AUTO_BUY_LIST
    -- (biar auto-buy gak delay 1-3 detik)
    --==================================================

    local salesHistory
    local pendingSalesHistory = false   -- <-- TAMBAHAN
    if (isUnderrap or isNuke) and not boosted then
        if inAutoBuyList then
            -- Item ada di AUTO_BUY_LIST: SKIP blocking fetch,
            -- tapi kasih tanda buat fetch belakangan (async)
            -- biar auto-buy gak delay 1-3 detik.
            pendingSalesHistory = true
        else
            -- Bukan item auto-buy: fetch langsung (butuh buat filter LOW)
            salesHistory = getSalesHistory(itemType, rapKey)

            if tierName == "LOW"
                and (not salesHistory
                    or not salesHistory.hasSalesDayOverThreshold) then
                if DEBUG then
                    warn(
                        "[LOW SALES FILTER] Skipped:",
                        itemName,
                        "no day with sales >",
                        MIN_SALES_COUNT
                    )
                end
                return
            end
        end
    end

    local isDeepUnderrap =
    isUnderrap
    and rap < 1000000
    and discount >
        DEEP_UNDERRAP_PERCENT
    and not boosted

    --==================================================
    -- DEBUG
    --==================================================

    if boosted then

        print(
            "⚡ BOOSTED:",
            itemName,
            "| Price:",
            price,
            "| RAP:",
            rap,
            "| Boost:",
            string.format("+%.0f%%", tonumber(boostPercent) or 0),
            "| Reason:",
            tostring(boostReason or "ForceBoost/registry")
        )
    end

    if isNuke then

        print(
            "☢️ NUKE:",
            itemName,
            "| Price:",
            price,
            "| Limit:",
            nukeLimit,
            "| RAP:",
            rap
        )
    end

    if isUnderrap then

        print(
            "🔥 UNDERRAP:",
            itemName,
            "| Price:",
            price,
            "| RAP:",
            rap,
            "| Tier:",
            tierName,
            "| Discount:",
            string.format(
                "%.2f%%",
                discount
            )
        )
    end

    --==================================================
    -- RETURN
    --==================================================

    if isUnderrap
        or boosted
        or isNuke then

        return {
            itemName = itemName,
            itemKey = itemKey,
            -- Varian dibaca dari data listing yang sedang diproses, bukan template sword.
            isFinisher = (
                typeof(listing.Item) == "table" and listing.Item.Finisher == true
            ) or listing.Finisher == true,
            isMount = (
                (typeof(listing.Item) == "table" and (
                    listing.Item.Mount == true
                    or string.lower(tostring(listing.Item.Type or listing.Item.ItemType or "")) == "mount"
                ))
                or listing.Mount == true
                or string.lower(tostring(listing.ItemType or listing.itemType or "")) == "mount"
            ),
            isAccessory = (
                (typeof(listing.Item) == "table" and (
                    listing.Item.Accessory == true
                    or string.lower(tostring(listing.Item.Type or listing.Item.ItemType or "")) == "accessory"
                ))
                or listing.Accessory == true
                or string.lower(tostring(listing.ItemType or listing.itemType or "")) == "accessory"
            ),
            rapKey = rapKey,
            itemType = itemType,
            price = price,
            rap = rap,
            discount = discount,
            profit = rap - price,
            tierName = tierName,
            boosted = boosted,
            boostPercent = boostPercent,
            boostReason = boostReason,
            boostMetrics = boostMetrics,
            nuke = isNuke,
            nukeLimit = nukeLimit,
            deepUnderrap = isDeepUnderrap,
            boothClaimed = boothMetadata.claimed,
            boothListingActive = boothMetadata.listingActive,
            boothLocation = boothMetadata.location,
            salesHistory = salesHistory,
            pendingSalesHistory = pendingSalesHistory,   -- <-- TAMBAHAN
        }
    end
end

--==================================================
-- SERVER HISTORY + SERVER BROWSER + PUBLIC API REJOIN
-- Sistem normal hop memakai RefreshServerBrowser/ServerBrowserTeleport.
-- Public Server API dipakai oleh auto-rejoin saat koneksi/teleport bermasalah.
--==================================================
local SERVER_HISTORY_FILE = "underap_server_history.json"
local SERVER_HISTORY_TTL_SECONDS = 25 * 60
local SHARED_SERVER_POOL_BASE = string.gsub(RELAY_ENDPOINT, "/notify$", "")
local SHARED_SERVER_POOL_MAX_CANDIDATES = 500

-- Request helper untuk shared server history di Worker yang sama dengan webhook relay.
local function requestSharedServerPool(path, payload)
    local accessKey = RELAY_ACCESS_KEY or globalEnvironment.__UNDERAP_RELAY_ACCESS_KEY
    if not isValidRelayAccessKey(accessKey) then
        return nil, "Access Key belum tersedia", false
    end
    if not REQUEST then
        return nil, "executor tidak menyediakan request/http_request", false
    end

    local requestOk, response = pcall(function()
        return safeRequest({
            Url = SHARED_SERVER_POOL_BASE .. path,
            Method = "POST",
            Headers = {
                ["Content-Type"] = "application/json",
                ["Authorization"] = "Bearer " .. accessKey,
            },
            Body = HttpService:JSONEncode(payload),
        }, 1)
    end)
    if not requestOk or type(response) ~= "table" then
        return nil, "request shared history gagal: " .. tostring(response), false
    end

    local status = tonumber(response.StatusCode or response.StatusCodeValue or response.Status)
    local responseBody = getResponseBody(response)
    local decoded
    if type(responseBody) == "string" and responseBody ~= "" then
        local decodeOk, result = pcall(function()
            return HttpService:JSONDecode(responseBody)
        end)
        if decodeOk and type(result) == "table" then
            decoded = result
        end
    end

    if (status and status >= 400) or response.Success == false
        or not decoded or decoded.ok ~= true then
        local detail = type(decoded) == "table" and decoded.error or responseBody
        return nil, "shared history HTTP " .. tostring(status or "unknown") .. ": " .. tostring(detail), false
    end

    return decoded, nil, true
end

local function markSharedServerVisited(placeId, jobId)
    if type(jobId) ~= "string" or jobId == "" then
        return false, "JobId kosong"
    end
    local result, err, ok = requestSharedServerPool("/servers/visit", {
        placeId = tostring(placeId),
        jobId = jobId,
    })
    if not ok then return false, err end
    if result.visited == true then return true end
    return false, "Worker tidak mengonfirmasi server saat ini"
end

local function selectSharedServerFromCandidates(candidates, currentPlaceId, currentJobId)
    if type(candidates) ~= "table" or #candidates == 0 then
        return nil, "tidak ada kandidat", true
    end

    local normalized = {}
    local originalByKey = {}
    local seen = {}
    for _, candidate in ipairs(candidates) do
        if type(candidate) == "table" then
            local jobId = candidate.JobId or candidate.jobId
            local placeId = candidate.PlaceId or candidate.placeId or currentPlaceId
            if type(jobId) == "string" and jobId ~= ""
                and placeId ~= nil and tostring(placeId):match("^%d+$") then
                local key = tostring(placeId) .. ":" .. jobId
                if not seen[key] then
                    seen[key] = true
                    table.insert(normalized, {
                        placeId = tostring(placeId),
                        jobId = jobId,
                    })
                    originalByKey[key] = {
                        JobId = jobId,
                        PlaceId = tonumber(placeId) or placeId,
                    }
                end
            end
        end
    end

    if #normalized == 0 then
        return nil, "kandidat tidak valid", true
    end
    if #normalized > SHARED_SERVER_POOL_MAX_CANDIDATES then
        for i = #normalized, 2, -1 do
            local j = math.random(1, i)
            normalized[i], normalized[j] = normalized[j], normalized[i]
        end
        while #normalized > SHARED_SERVER_POOL_MAX_CANDIDATES do
            local removed = table.remove(normalized)
            originalByKey[removed.placeId .. ":" .. removed.jobId] = nil
        end
    end

    local result, err, requestOk = requestSharedServerPool("/servers/select", {
        currentPlaceId = tostring(currentPlaceId),
        currentJobId = tostring(currentJobId),
        candidates = normalized,
    })
    if not requestOk then
        return nil, err, false
    end

    local selected = result.selected
    if type(selected) ~= "table" then
        return nil, "semua kandidat masuk cooldown shared 25 menit", true
    end

    local key = tostring(selected.placeId) .. ":" .. tostring(selected.jobId)
    local original = originalByKey[key]
    if original then return original, nil, true end
    return {
        JobId = tostring(selected.jobId),
        PlaceId = tonumber(selected.placeId) or selected.placeId,
    }, nil, true
end

local function releaseSharedServerReservation(target)
    if type(target) ~= "table" then return false end
    local jobId = target.JobId or target.jobId
    local placeId = target.PlaceId or target.placeId
    if type(jobId) ~= "string" or jobId == "" or placeId == nil then
        return false
    end
    local result = requestSharedServerPool("/servers/release", {
        placeId = tostring(placeId),
        jobId = jobId,
    })
    return result ~= nil
end

local SERVER_HISTORY_FILE_AVAILABLE =
    type(readfile) == "function"
    and type(writefile) == "function"

if not SERVER_HISTORY_FILE_AVAILABLE then
    warn("[SERVER HISTORY] File API tidak lengkap; riwayat lokal hanya bertahan selama global environment executor masih hidup.")
end

local function loadServerHistory()
    local history = {}
    local seen = {}
    local now = os.time()
    local times = {}
    local memoryTimes = globalEnvironment.__UNDERAP_SERVER_HISTORY_TIMES

    local function addEntry(entry, fallbackTime)
        local jobId = entry
        local visitedAt = nil
        if type(entry) == "table" then
            jobId = entry.jobId or entry.JobId
            visitedAt = tonumber(entry.visitedAt or entry.timestamp or entry.time)
        elseif type(jobId) == "string" and type(memoryTimes) == "table" then
            visitedAt = tonumber(memoryTimes[jobId])
        end
        if type(jobId) ~= "string" or jobId == "" or seen[jobId] then
            return
        end
        -- Format lama hanya menyimpan JobId. Anggap baru saat migrasi pertama.
        visitedAt = visitedAt or fallbackTime or now
        if visitedAt > now then visitedAt = now end
        if now - visitedAt < SERVER_HISTORY_TTL_SECONDS then
            seen[jobId] = true
            times[jobId] = visitedAt
            table.insert(history, jobId)
        end
    end

    if type(readfile) == "function" then
        local shouldRead = true
        if type(isfile) == "function" then
            local checkOk, exists = pcall(isfile, SERVER_HISTORY_FILE)
            shouldRead = checkOk and exists == true
        end
        if shouldRead then
            local ok, saved = pcall(function()
                return HttpService:JSONDecode(readfile(SERVER_HISTORY_FILE))
            end)
            if ok and type(saved) == "table" then
                local entries = type(saved.entries) == "table" and saved.entries or saved
                for _, entry in ipairs(entries) do
                    addEntry(entry)
                end
            end
        end
    end

    local memoryHistory = globalEnvironment.__UNDERAP_SERVER_HISTORY
    if type(memoryHistory) == "table" then
        for _, entry in ipairs(memoryHistory) do
            addEntry(entry)
        end
    end

    globalEnvironment.__UNDERAP_SERVER_HISTORY = history
    globalEnvironment.__UNDERAP_SERVER_HISTORY_TIMES = times
    return history
end

local function saveServerHistory(history)
    local normalized = {}
    local seen = {}
    local now = os.time()
    local times = globalEnvironment.__UNDERAP_SERVER_HISTORY_TIMES or {}
    local entries = {}

    for _, jobId in ipairs(history or {}) do
        local visitedAt = tonumber(times[jobId]) or now
        if type(jobId) == "string" and jobId ~= "" and not seen[jobId]
            and now - visitedAt < SERVER_HISTORY_TTL_SECONDS then
            seen[jobId] = true
            times[jobId] = visitedAt
            table.insert(normalized, jobId)
            table.insert(entries, { jobId = jobId, visitedAt = visitedAt })
        end
    end

    globalEnvironment.__UNDERAP_SERVER_HISTORY = normalized
    globalEnvironment.__UNDERAP_SERVER_HISTORY_TIMES = times
    if type(writefile) == "function" then
        pcall(function()
            writefile(SERVER_HISTORY_FILE, HttpService:JSONEncode({
                version = 2,
                ttlSeconds = SERVER_HISTORY_TTL_SECONDS,
                entries = entries,
            }))
        end)
    end
end

local function rememberVisitedServer(history, jobId)
    if type(jobId) ~= "string" or jobId == "" then
        return history
    end
    local found = false
    for _, savedJobId in ipairs(history) do
        if savedJobId == jobId then
            found = true
            break
        end
    end
    local times = globalEnvironment.__UNDERAP_SERVER_HISTORY_TIMES or {}
    times[jobId] = os.time()
    globalEnvironment.__UNDERAP_SERVER_HISTORY_TIMES = times
    if not found then table.insert(history, jobId) end
    saveServerHistory(history)
    return history
end

local initialServerHistory = loadServerHistory()
rememberVisitedServer(initialServerHistory, game.JobId)
print(
    "[SERVER HISTORY] JobId saat ini:",
    game.JobId,
    "| server unik tersimpan (25 menit):",
    #initialServerHistory
)

local function fetchPublicServerPage(placeId, cursor, sortOrder)
	local sort = sortOrder == "Desc" and "Desc" or "Asc"
	local url = string.format(
		"https://games.roblox.com/v1/games/%s/servers/Public?sortOrder=%s&excludeFullGames=true&limit=100",
		tostring(placeId), sort
	)
	if type(cursor) == "string" and cursor ~= "" then
		url ..= "&cursor=" .. HttpService:UrlEncode(cursor)
	end

	local requestOk, response = pcall(function()
		return httpRequest({ Url = url, Method = "GET" })
	end)
	if not requestOk then
		return nil, "request gagal: " .. tostring(response)
	end

	local statusCode
	local body
	if type(response) == "table" then
		statusCode = tonumber(response.StatusCode or response.Status or response.status_code)
		body = response.Body or response.body
	elseif type(response) == "string" then
		body = response
	end
	if statusCode and (statusCode < 200 or statusCode >= 300) then
		return nil, "HTTP " .. tostring(statusCode)
	end
	if type(body) ~= "string" or body == "" then
		return nil, "response body kosong"
	end

	local decodeOk, page = pcall(function()
		return HttpService:JSONDecode(body)
	end)
	if not decodeOk or type(page) ~= "table" or type(page.data) ~= "table" then
		return nil, "response JSON server tidak valid"
	end
	return page
end

local function resetPublicServerSearchPass(search)
	search.Cursor = nil
	search.EndReached = false
	search.FoundOtherServer = false
	search.PageStarted = false
	search.Queue = {}
	search.Queued = {}
	search.SeenCursors = {}
	search.SortOrder = math.random(1, 2) == 1 and "Asc" or "Desc"
	search.SharedError = nil
end

local function createPublicServerSearch()
	local search = {
		Attempted = {},
	}
	resetPublicServerSearchPass(search)
	return search
end

local function takeQueuedPublicServer(search, visited, currentJobId, placeId)
    local eligible = {}
    for _, candidate in ipairs(search.Queue) do
        if candidate.JobId ~= currentJobId
            and not visited[candidate.JobId]
            and not search.Attempted[candidate.JobId] then
            table.insert(eligible, candidate)
        end
    end
    if #eligible == 0 then return nil end

    local selected, selectionError, requestOk = selectSharedServerFromCandidates(
        eligible, placeId, currentJobId
    )
    if not requestOk then
        search.SharedError = selectionError
        return nil
    end

    if not selected then
        local batchIds = {}
        for _, candidate in ipairs(eligible) do
            batchIds[candidate.JobId] = true
            search.Attempted[candidate.JobId] = true
            search.Queued[candidate.JobId] = nil
        end
        local remaining = {}
        for _, candidate in ipairs(search.Queue) do
            if not batchIds[candidate.JobId] then table.insert(remaining, candidate) end
        end
        search.Queue = remaining
        return nil
    end

    local remaining = {}
    for _, candidate in ipairs(search.Queue) do
        if candidate.JobId ~= selected.JobId then table.insert(remaining, candidate) end
    end
    search.Queue = remaining
    search.Queued[selected.JobId] = nil
    search.Attempted[selected.JobId] = true
    return selected
end

local function restartExhaustedPublicServerSearch(search, currentJobId)
	local hadOtherServers = search.FoundOtherServer

	-- Riwayat bersama memiliki TTL 25 menit. Jangan menghapus daftar Attempted
	-- di tengah pass ini agar snapshot yang sama tidak diproses berulang.
	search.Attempted = {}
	resetPublicServerSearchPass(search)

	if hadOtherServers then
		return nil, "semua server yang ditemukan sudah pernah dicoba; menunggu server baru", false
	end
	return nil, "belum ada server lain; mencari lagi tanpa reset history", false
end

local function getNextUnvisitedPublicServer(search, placeId, currentJobId)
	local history = loadServerHistory()
	local visited = {}
	for _, jobId in ipairs(history) do
		visited[jobId] = true
	end
	visited[currentJobId] = true

	local queued = takeQueuedPublicServer(search, visited, currentJobId, placeId)
	if search.SharedError then
		local sharedError = search.SharedError
		search.SharedError = nil
		return nil, sharedError, false
	end
	if queued then
		rememberVisitedServer(history, queued.JobId)
		return queued, "server baru", false
	end
	if search.EndReached then
		-- Mulai ulang pembacaan halaman, tetapi pertahankan semua JobId yang pernah dicoba.
		return restartExhaustedPublicServerSearch(search, currentJobId)
	end

	for _ = 1, SERVER_API_MAX_PAGES_PER_SEARCH do
		local cursorKey = search.Cursor or "__FIRST_PAGE__"
		if search.SeenCursors[cursorKey] then
			resetPublicServerSearchPass(search)
			return nil, "cursor server berulang; pencarian diulang dari awal", false
		end

		local page, fetchError = fetchPublicServerPage(placeId, search.Cursor, search.SortOrder)
		if not page then
			return nil, fetchError, false
		end
		search.SeenCursors[cursorKey] = true
		search.PageStarted = true

		for _, server in ipairs(page.data) do
			local jobId = server.id
			local playing = tonumber(server.playing) or 0
			local maxPlayers = tonumber(server.maxPlayers) or math.huge
			if type(jobId) == "string" and jobId ~= "" and playing < maxPlayers then
				if jobId ~= currentJobId then
					search.FoundOtherServer = true
					if
						not visited[jobId]
						and not search.Attempted[jobId]
						and not search.Queued[jobId]
					then
						search.Queued[jobId] = true
						table.insert(search.Queue, {
							JobId = jobId,
							PlaceId = placeId,
						})
					end
				end
			end
		end

		local nextCursor = page.nextPageCursor
		if type(nextCursor) ~= "string" or nextCursor == "" then
			nextCursor = nil
		end
		search.Cursor = nextCursor
		search.EndReached = nextCursor == nil

		queued = takeQueuedPublicServer(search, visited, currentJobId, placeId)
		if search.SharedError then
			local sharedError = search.SharedError
			search.SharedError = nil
			return nil, sharedError, false
		end
		if queued then
			rememberVisitedServer(history, queued.JobId)
			return queued, "server baru", false
		end

		if search.EndReached then
			-- Tidak ada kandidat baru pada pass ini. Jangan pernah hapus history:
			-- tunggu server baru muncul dan temukan saat refresh halaman berikutnya.
			return restartExhaustedPublicServerSearch(search, currentJobId)
		end
	end

	return nil, "melanjutkan halaman server berikutnya", false
end

local function TeleportNewPlaza(regionFilter)
    local browserReady =
        RefreshServerBrowser ~= nil
        and ServerBrowserTeleport ~= nil
        and ServerBrowserData ~= nil
        and UniverseIds ~= nil

    if not browserReady then
        warn("[SERVER HOP] Remote browser tidak lengkap; akan memakai Public Server API fallback.")
    end

    -- Search state dipertahankan sepanjang worker agar cursor/target tidak diulang.
    local publicFallbackSearch = createPublicServerSearch()
    local emptyResponseCount = browserReady and 0 or 2

    local function tryPublicServerFallback()
        if not httpRequest then
            return false, "executor tidak menyediakan request/http_request"
        end

        local target, searchMessage = getNextUnvisitedPublicServer(
            publicFallbackSearch,
            game.PlaceId,
            game.JobId
        )
        if not target then
            return false, searchMessage or "Public Server API belum menemukan target"
        end

        task.wait(TELEPORT_DELAY_SECONDS)
        setNormalHopPending(target)
        local teleportOk, teleportError = pcall(function()
            TeleportService:TeleportToPlaceInstance(
                target.PlaceId,
                target.JobId,
                LocalPlayer
            )
        end)

        if teleportOk then
            print("[SERVER HOP] Public API fallback menuju server:", target.JobId)
            return true
        end

        clearNormalHopPending()
        releaseSharedServerReservation(target)
        return false, "TeleportToPlaceInstance gagal: " .. tostring(teleportError)
    end

    while true do
        local autoRejoinState = globalEnvironment.__UNDERAP_AUTO_REJOIN_STATE
        if autoRejoinState and autoRejoinState.Rejoining then
            return false
        end

        if browserReady then
            local refreshOk, serverBuffers = pcall(function()
                return RefreshServerBrowser:InvokeServer(regionFilter)
            end)

            if not refreshOk or type(serverBuffers) ~= "table" then
                emptyResponseCount += 1
                warn(
                    "[SERVER HOP] RefreshServerBrowser tidak memberi tabel (",
                    tostring(emptyResponseCount),
                    "/2 ): ",
                    tostring(serverBuffers)
                )
            else
                emptyResponseCount = 0
                local printed = {}
                local jobsId = {}
                local browserSnapshotValid = true
                local hasOtherVisibleServer = false
                local history = loadServerHistory()
                rememberVisitedServer(history, game.JobId)
                local visited = { [game.JobId] = true }
                for _, jobId in ipairs(history) do
                    visited[jobId] = true
                end

                for _, buffer in pairs(serverBuffers) do
                    if buffer then
                        local decodeOk, serverData = pcall(function()
                            return ServerBrowserData.readReplicationBuffer(buffer)
                        end)
                        if not decodeOk or type(serverData) ~= "table" then
                            browserSnapshotValid = false
                        elseif
                            (
                                serverData.placeId == UniverseIds.TradingPlaza.PlaceId
                                or serverData.placeId == UniverseIds.ProTradingPlaza.PlaceId
                            )
                            and type(serverData.jobId) == "string"
                            and serverData.jobId ~= ""
                            and not printed[serverData.jobId]
                        then
                            printed[serverData.jobId] = true
                            local candidate = {
                                jobId = serverData.jobId,
                                placeId = serverData.placeId,
                            }
                            if serverData.jobId ~= game.JobId then
                                hasOtherVisibleServer = true
                            end
                            if serverData.jobId ~= game.JobId and not visited[serverData.jobId] then
                                table.insert(jobsId, candidate)
                            end
                        end
                    end
                end

                local triedCandidate = false
                local sharedSelectionFailed = false
                while #jobsId > 0 do
                    autoRejoinState = globalEnvironment.__UNDERAP_AUTO_REJOIN_STATE
                    if autoRejoinState and autoRejoinState.Rejoining then
                        return false
                    end

                    local candidate, selectionError, requestOk = selectSharedServerFromCandidates(
                        jobsId, game.PlaceId, game.JobId
                    )
                    if not requestOk then
                        warn("[SERVER HOP] Shared history gagal; hop ditahan agar akun tidak memilih server yang sama:", tostring(selectionError))
                        sharedSelectionFailed = true
                        break
                    end
                    if not candidate then
                        warn("[SERVER HOP] Semua kandidat browser masih masuk cooldown shared 25 menit.")
                        emptyResponseCount = 2
                        break
                    end

                    for i = #jobsId, 1, -1 do
                        if jobsId[i].jobId == candidate.JobId then
                            table.remove(jobsId, i)
                            break
                        end
                    end
                    triedCandidate = true
                    rememberVisitedServer(history, candidate.JobId)
                    print("[SERVER HOP] Kandidat acak shared dipilih:", candidate.JobId)
                    task.wait(TELEPORT_DELAY_SECONDS)
                    setNormalHopPending(candidate)
                    local teleportCallOk, result = pcall(function()
                        return ServerBrowserTeleport:InvokeServer(candidate.JobId, candidate.PlaceId)
                    end)
                    if teleportCallOk and result == true then
                        return true
                    end
                    clearNormalHopPending()
                    releaseSharedServerReservation(candidate)
                end

                if sharedSelectionFailed then
                    emptyResponseCount = 2
                end

                if #jobsId == 0 and browserSnapshotValid then
                    if triedCandidate then
                        warn("[SERVER HOP] Kandidat browser sudah dicoba/gagal; beralih ke Public Server API tanpa reset history.")
                    elseif hasOtherVisibleServer then
                        warn("[SERVER HOP] Server pada snapshot browser sudah pernah dikunjungi; beralih ke Public Server API.")
                    else
                        warn("[SERVER HOP] Tidak ada server baru pada snapshot browser; beralih ke Public Server API.")
                    end
                    emptyResponseCount = 2
                elseif #jobsId == 0 and not browserSnapshotValid then
                    warn("[SERVER HOP] Snapshot browser tidak lengkap; tidak reset history, mencoba Public Server API.")
                    emptyResponseCount = 2
                end
            end
        end

        -- Dua respons nil/error atau snapshot tanpa kandidat baru akan memakai API
        -- publik. History tidak direset hanya karena browser menampilkan subset server.
        if not browserReady or emptyResponseCount >= 2 then
            warn("[SERVER HOP] Refresh browser tidak tersedia/gagal 2 kali; mencoba Public Server API fallback.")
            local fallbackOk, fallbackMessage = tryPublicServerFallback()
            if fallbackOk then
                return true
            end
            warn("[SERVER HOP] Public API fallback:", tostring(fallbackMessage))
            emptyResponseCount = 0
            task.wait(SERVER_BROWSER_RETRY_SECONDS)
        else
            task.wait(
                emptyResponseCount > 0 and SERVER_BROWSER_RETRY_SECONDS
                    or TELEPORT_DELAY_SECONDS
            )
        end
    end
end


-- Satu pintu masuk normal hop agar tidak berbenturan dengan auto-rejoin.
serverHop = function()
    if not ENABLE_SERVER_HOP then
        print("[SERVER HOP] Disabled.")
        return false
    end

    local rejoinState = globalEnvironment.__UNDERAP_AUTO_REJOIN_STATE
    if rejoinState and rejoinState.Rejoining then
        print("[SERVER HOP] Normal hop dilewati karena auto-rejoin sedang aktif.")
        return false
    end

    local activeHop = globalEnvironment.__UNDERAP_SERVER_HOP_RUNNING
    if type(activeHop) == "table" and activeHop.JobId == game.JobId then
        warn("[SERVER HOP] Worker normal sudah berjalan; permintaan duplikat dilewati.")
        return false
    end

    local hopState = { JobId = game.JobId }
    globalEnvironment.__UNDERAP_SERVER_HOP_RUNNING = hopState
    local ok, result = pcall(TeleportNewPlaza, nil)
    if globalEnvironment.__UNDERAP_SERVER_HOP_RUNNING == hopState then
        globalEnvironment.__UNDERAP_SERVER_HOP_RUNNING = nil
    end
    if not ok then
        warn("[SERVER HOP] TeleportNewPlaza berhenti karena error:", tostring(result))
        return false
    end
    return result
end

--==================================================
-- SCAN BOOTH LISTINGS
--==================================================

local function scan()

    if scanInProgress then
        print("[Scanner] Scan masih berjalan, skip.")
        return
    end

    if SAFE_MODE and not canDoScan() then
        print("[Scanner] Anti-kick cooldown aktif, skip scan.")
        return
    end

    scanInProgress = true
    lastScanAt = os.clock()

    print(
        "======================================"
    )

    print(
        "[Scanner] Starting booth scan..."
    )

    print(
        "======================================"
    )

    --==================================================
    -- GET BOOTH DATA
    --==================================================

    local data, loadedListingCount, snapshotStable =
        getLoadedBoothData()

    if not data then

        warn(
            "[Scanner] BoothListings returned nil."
        )

        serverHop()
        scanInProgress = false
        return
    end

    loadedListingCount = tonumber(loadedListingCount) or countListings(data)
    if snapshotStable then
        print("[Scanner] Booth snapshot stabil:", loadedListingCount, "listing.")
    else
        warn("[Scanner] Snapshot tidak stabil sampai timeout; memindai snapshot terbesar yang berhasil diterima:", loadedListingCount, "listing.")
    end

    local boothsByOwnerId = buildBoothIndex()

    if loadedListingCount == 0 then

        warn("[Scanner] Tidak ada booth yang termuat; memulai server hop.")

        serverHop()
        scanInProgress = false
        return
    end

    --==================================================
    -- RAW DUMP
    --==================================================

    if DEBUG
        and DUMP_RAW_DATA then

        print(
            "[Scanner] RAW BoothListings:"
        )

        print(
            dump(data)
        )
    end

    local count = 0
    local detectedCount = 0
    local parserErrorCount = 0
    local seenListings = {}
    local groupedListings = {}

    --==================================================
    -- SCAN ALL BOOTHS
    --==================================================

    for ownerId, listings in pairs(data) do

        if typeof(listings) == "table" then

            for listingId, listing
                in pairs(listings) do

                count += 1

                local listingData = typeof(listing) == "table" and listing or nil
                local itemKey = listingData and (
                    listingData.ItemKey or listingData.itemKey
                    or listingData.Key or listingData.key
                )
                local itemType = listingData and (
                    listingData.ItemType or listingData.itemType
                    or listingData.Type or listingData.type
                    or listingData.Category or listingData.category
                )
                local price = listingData and (listingData.Price or listingData.price)
                local listingSignature = tostring(ownerId) .. ":" .. tostring(listingId)
                    .. ":" .. tostring(itemKey) .. ":" .. tostring(itemType) .. ":" .. tostring(price)

                if seenListings[listingSignature] then
                    continue
                end

                seenListings[listingSignature] = true

                local inspectOk, result = pcall(
                    inspectListing,
                    ownerId,
                    listingId,
                    listing,
                    boothsByOwnerId
                )

                if not inspectOk then
                    parserErrorCount += 1
                    warn(
                        "[Scanner] Gagal memproses listing:",
                        tostring(ownerId),
                        tostring(listingId),
                        tostring(result)
                    )
                elseif result then

                    detectedCount += 1

--==================================================
-- AUTO-BUY (TAMBAHAN)
--==================================================

--==================================================
-- AUTO-BUY (harga maksimum dihitung dari RAP terkini)
--==================================================
if AUTO_BUY_ENABLED
    and not result.boosted
    and not (
        isNormalOnlyAutoBuyItem(result.itemName)
        and (
            result.isFinisher
            or result.isMount
            or result.isAccessory
        )
    ) then
    -- Prioritas harga maksimum:
    -- 1) Kalau item ada di NUKE_ITEMS, gunakan limit tetap dari NUKE list.
    --    Contoh Queen Blade limit 27,500 => tetap bisa dibeli sampai 27,500
    --    walaupun RAP sekarang 21,000.
    -- 2) Kalau tidak ada di NUKE_ITEMS, gunakan RAP terbaru - gap AUTO_BUY_LIST.
    local nukeMaxPrice = tonumber(result.nukeLimit)
    local itemGap = findAutoBuyGap(result.itemName)
    if itemGap == nil then
        itemGap = findAutoBuyGap(result.rapKey)
    end

    local maxPrice
    if nukeMaxPrice ~= nil and nukeMaxPrice >= 0 then
        maxPrice = nukeMaxPrice
    elseif itemGap ~= nil and itemGap >= 0 and tonumber(result.rap) then
        maxPrice = math.max(0, tonumber(result.rap) - itemGap)
    end

    if maxPrice then
        local priceRule = (nukeMaxPrice ~= nil and nukeMaxPrice >= 0)
            and "NUKE limit"
            or "RAP-gap"
        print(string.format("[AUTO-BUY] 🎯 MATCH: %s | rule: %s | price: %d | max: %d",
            result.itemName, priceRule, result.price, maxPrice))

        if result.price <= maxPrice then
            if not result.boothClaimed then
                print(string.format(
                    "[AUTO-BUY] ⏭️ Skip auto-buy (booth belum claim): %s | seller: %s | loc: %s",
                    result.itemName, tostring(ownerId), tostring(result.boothLocation)
                ))
            else
                local success = attemptPurchase(
                    ownerId, listingId,
                    result.itemName, result.price, maxPrice
                )
                if success then
                    -- ⬇️ LOG + CATCH ERROR
                    local webhookOk, webhookErr = pcall(function()
                        return sendAutoBuyWebhook(
                            result.itemName, result.itemType, result.itemKey,
                            result.price, result.rap, result.profit, result.discount, ownerId,
                            result.boothClaimed, result.boothLocation, result.boothListingActive
                        )
                    end)

                    if not webhookOk then
                        warn("[AUTO-BUY WEBHOOK] ❌ ERROR:", tostring(webhookErr))
                    else
                        if webhookErr == true then
                            print("[AUTO-BUY WEBHOOK] ✅ Terkirim:", result.itemName)
                        else
                            warn("[AUTO-BUY WEBHOOK] ⚠️ Return false:", result.itemName)
                        end
                    end
                end
            end
        end
    end
end   -- ⬅️ INI YANG HILANG, TAMBAHKAN

-- ⬇️ TAMBAHKAN BLOK INI ⬇️
if result.pendingSalesHistory and not result.salesHistory then
    pcall(function()
        result.salesHistory = getSalesHistory(result.itemType, result.rapKey)
    end)
end

                    groupedListings[ownerId] =
                        groupedListings[ownerId]
                        or {}

                    table.insert(
                        groupedListings[ownerId],
                        result
                    )
                end
            end
        end
    end

    if count ~= loadedListingCount then
        warn(
            "[Scanner] Perbedaan jumlah snapshot dan iterasi:",
            "snapshot =", loadedListingCount,
            "| iterasi =", count
        )
    end

    --==================================================
    -- WEBHOOK PHASE
    --==================================================

    print(
        "======================================"
    )

    print(
        "[Webhook] Starting webhook phase..."
    )

    print(
        "[Webhook] Detected:",
        detectedCount
    )

    print(
        "======================================"
    )

    local webhookCount = 0

    for ownerId, listings
        in pairs(groupedListings) do

        for _, listing
            in ipairs(listings) do

            if SAFE_MODE and webhookCount >= SAFE_MAX_WEBHOOKS_PER_SCAN then
                break
            end

            --==========================================
            -- 1. NUKE (paling prioritas)
            --==========================================

            if listing.nuke then

                if SAFE_MODE and webhookCount >= SAFE_MAX_WEBHOOKS_PER_SCAN then
                    break
                end

                local sent =
                    sendWebhook(
                        "NUKE",
                        ownerId,
                        listing
                    )

                if sent then
                    webhookCount += 1
                end

                task.wait(
                    WEBHOOK_DELAY_SECONDS
                )
            end

            --==========================================
            -- 2. DEEP UNDERRAP (>= 50%)
            --==========================================

            if listing.deepUnderrap
                and not listing.nuke
                and not listing.boosted then

                if SAFE_MODE and webhookCount >= SAFE_MAX_WEBHOOKS_PER_SCAN then
                    break
                end

                local sent =
                    sendWebhook(
                        "DEEP_UNDERRAP",
                        ownerId,
                        listing
                    )

                if sent then
                    webhookCount += 1
                end

                task.wait(
                    WEBHOOK_DELAY_SECONDS
                )
            end

            --==========================================
            -- 3. NORMAL UNDERRAP (LOW / MID / HIGH / 100K+)
            --==========================================

            if listing.price < listing.rap
                and listing.discount >=
                    getUnderrapThreshold(
                        listing.tierName
                    )
                and not listing.boosted
                and not listing.nuke
                and not listing.deepUnderrap then

                local webhookType =
                    listing.tierName

                if SAFE_MODE and webhookCount >= SAFE_MAX_WEBHOOKS_PER_SCAN then
                    break
                end

                local sent =
                    sendWebhook(
                        webhookType,
                        ownerId,
                        listing
                    )

                if sent then
                    webhookCount += 1
                end

                task.wait(
                    WEBHOOK_DELAY_SECONDS
                )
            end

            --==========================================
            -- 4. BOOSTED (terakhir)
            --==========================================

            local boostedIsUnderrap =
                listing.boosted
                and type(listing.price) == "number"
                and type(listing.rap) == "number"
                and type(listing.discount) == "number"
                and listing.price < listing.rap
                and listing.discount >= getUnderrapThreshold(listing.tierName)
                and not listing.nuke

            if boostedIsUnderrap then

                if SAFE_MODE and webhookCount >= SAFE_MAX_WEBHOOKS_PER_SCAN then
                    break
                end

                local sent =
                    sendWebhook(
                        "BOOSTED",
                        ownerId,
                        listing
                    )

                if sent then
                    webhookCount += 1
                end

                task.wait(
                    WEBHOOK_DELAY_SECONDS
                )
            elseif listing.boosted and DEBUG then
                print(
                    "[WEBHOOK SKIP] BOOSTED bukan underrap:",
                    listing.itemName,
                    "| Price:",
                    listing.price,
                    "| RAP:",
                    listing.rap,
                    "| Discount:",
                    listing.discount
                )
            end
        end
    end

    --==================================================
    -- SCAN SUMMARY
    --==================================================

    print(
        "======================================"
    )

    print(
        "[Scanner] Listings in snapshot:",
        loadedListingCount
    )

    print(
        "[Scanner] Listings scanned:",
        count
    )

    print(
        "[Scanner] Listing parser errors:",
        parserErrorCount
    )

    print(
        "[Scanner] Underrap/special detected:",
        detectedCount
    )

    print(
        "[Webhook] Webhooks processed:",
        webhookCount
    )

    print(
        "======================================"
    )

    --==================================================
    -- SERVER HOP ONLY AFTER WEBHOOK
    --==================================================

    if ENABLE_SERVER_HOP then

        print(
            "[Scanner] Webhook phase selesai."
        )

        if SAFE_MODE then
            print(
                "[Scanner] Anti-kick mode aktif: hop dibatasi dan tidak spam."
            )
        end

        print(
            "[Scanner] Starting server hop..."
        )

        -- Normal hop memakai browser internal game setelah semua webhook selesai.
        serverHop()

    else

        print(
            "[Server Hop] Disabled."
        )
    end

    scanInProgress = false
end

--// LOAD AUTO REJOIN BEFORE SCANNING
-- Menangani disconnect/kick dan Error 279 saat perpindahan server.
-- Untuk 279, script mencoba tombol Retry lebih dulu. Jika prompt tetap muncul,
-- script pindah ke JobId publik lain agar tidak berhenti di loading screen.
do
	local AUTO_REJOIN_VERSION = 9
	local previousState = globalEnvironment.__UNDERAP_AUTO_REJOIN_STATE

	if
		previousState
		and previousState.Alive
		and previousState.Version == AUTO_REJOIN_VERSION
		and previousState.JobId == game.JobId
	then
		print("[AUTO REJOIN] sudah aktif untuk server ini")
	else
		-- Bersihkan listener versi sebelumnya saat file dijalankan ulang.
		if previousState then
			previousState.Alive = false
			for _, connection in ipairs(previousState.Connections or {}) do
				pcall(function()
					connection:Disconnect()
				end)
			end
		end

		local PlayersService = game:GetService("Players")
		local TeleportService = game:GetService("TeleportService")
		local CoreGui
		local GuiService = game:GetService("GuiService")
		local LogService = game:GetService("LogService")

		-- CoreGui kadang belum bisa diakses oleh executor saat script mulai.
		-- Jangan hentikan script utama; watcher prompt akan mencoba mengambilnya lagi.
		local function resolveCoreGui()
			if CoreGui then
				return CoreGui
			end

			local success, service = pcall(function()
				return game:GetService("CoreGui")
			end)
			if success and service then
				CoreGui = service
			end
			return CoreGui
		end

		resolveCoreGui()
		local LocalPlayer = PlayersService.LocalPlayer
		local PlaceId = game.PlaceId

		local state = {
			Alive = true,
			Attempts = 0,
			Connections = {},
			FreshServerWorkerRunning = false,
			JobId = game.JobId,
			LastSearchMessage = nil,
			NextAttemptAt = 0,
			PromptRecoveryRunning = false,
			Rejoining = false,
			ServerSearch = createPublicServerSearch(),
			TargetServer = nil,
			Version = AUTO_REJOIN_VERSION,
			WatchedPrompts = setmetatable({}, { __mode = "k" }),
		}
		globalEnvironment.__UNDERAP_AUTO_REJOIN_STATE = state

		local ERROR_PATTERNS = {
			"error code: 267",
			"error code 267",
			"error code: 277",
			"error code 277",
			"error code: 279",
			"error code 279",
			"connection failed",
			"failed to connect to the experience",
			"failed to connect",
			"no response from server",
			"please try again",
			"connection lost",
			"lost connection",
			"server kick message",
			"you were kicked",
			"kicked from this experience",
			"server shutdown",
		}

		local function trackConnection(connection)
			table.insert(state.Connections, connection)
			return connection
		end

		local function containsConnectionError(value)
			local lower = string.lower(tostring(value or ""))
			for _, pattern in ipairs(ERROR_PATTERNS) do
				if string.find(lower, pattern, 1, true) then
					return true, lower
				end
			end
			return false, lower
		end

		local function isVisible(instance)
			if not instance or not instance.Parent then
				return false
			end

			local visible = true
			pcall(function()
				local current = instance
				while current and current ~= CoreGui do
					if current:IsA("GuiObject") and not current.Visible then
						visible = false
						break
					end
					if current:IsA("LayerCollector") and not current.Enabled then
						visible = false
						break
					end
					current = current.Parent
				end
			end)
			return visible
		end

		local function readObjectText(object)
			local text = ""
			pcall(function()
				if
					object:IsA("TextLabel")
					or object:IsA("TextButton")
					or object:IsA("TextBox")
				then
					text = tostring(object.Text or "")
				end
			end)
			return text
		end

		local function collectPromptText(root)
			if not root then
				return ""
			end

			local parts = {}
			local rootText = readObjectText(root)
			if rootText ~= "" then
				table.insert(parts, rootText)
			end

			for _, descendant in ipairs(root:GetDescendants()) do
				if isVisible(descendant) then
					local text = readObjectText(descendant)
					if text ~= "" then
						table.insert(parts, text)
					end
				end
			end
			return table.concat(parts, " | ")
		end

		local function findConnectionPrompt()
			local coreGui = resolveCoreGui()
			if not coreGui then
				return nil, nil
			end

			local roots = {}
			pcall(function()
				for _, name in ipairs({
					"ErrorPrompt",
					"RobloxKickScreen",
					"PromptOverlay",
					"promptOverlay",
					"ErrorFrame",
				}) do
					local found = coreGui:FindFirstChild(name, true)
					if found then
						table.insert(roots, found)
					end
				end
			end)

			for _, root in ipairs(roots) do
				if isVisible(root) then
					local promptText = collectPromptText(root)
					local matched = containsConnectionError(promptText)
					if matched then
						return root, promptText
					end
				end
			end

			-- Fallback untuk layout CoreGui yang nama frame-nya berubah.
			local descendants = {}
			pcall(function()
				descendants = coreGui:GetDescendants()
			end)
			for _, object in ipairs(descendants) do
				if
					(
						object:IsA("TextLabel")
						or object:IsA("TextButton")
						or object:IsA("TextBox")
					)
					and isVisible(object)
				then
					local text = readObjectText(object)
					local matched = containsConnectionError(text)
					if matched then
						local current = object
						while current and current.Parent ~= coreGui do
							current = current.Parent
						end
						local root = current or object
						return root, text
					end
				end
			end
			return nil, nil
		end

		local function clearErrorPrompt()
			pcall(function()
				GuiService:ClearError()
			end)
		end

		-- Worker server baru. Selalu memilih melalui shared server pool.
		local function startFreshServerWorker(reason)
			if state.FreshServerWorkerRunning or not state.Alive then
				return
			end

			state.Rejoining = true
			state.FreshServerWorkerRunning = true
			state.NextAttemptAt = os.clock() + TELEPORT_DELAY_SECONDS
			warn("[AUTO REJOIN] pindah ke server lain:", reason or "unknown")

			task.spawn(function()
				local searchesWithoutTarget = 0
				while state.Alive and game.JobId == state.JobId do
					if os.clock() >= state.NextAttemptAt then
						if not state.TargetServer then
							local target, searchMessage = getNextUnvisitedPublicServer(
								state.ServerSearch,
								PlaceId,
								state.JobId
							)
							if target then
								target.Attempts = 0
								state.TargetServer = target
								state.LastSearchMessage = nil
								searchesWithoutTarget = 0
								print("[AUTO REJOIN] target server baru:", target.JobId)
							else
								searchesWithoutTarget += 1
								if searchMessage ~= state.LastSearchMessage then
									state.LastSearchMessage = searchMessage
									warn("[AUTO REJOIN] pencarian server:", searchMessage)
								end
							end
						end

						local target = state.TargetServer
						if target then
							state.Attempts += 1
							target.Attempts += 1
							state.NextAttemptAt = os.clock() + TELEPORT_DELAY_SECONDS
							clearErrorPrompt()
							print("[AUTO REJOIN] percobaan teleport", state.Attempts)

							local ok, teleportError = pcall(function()
								TeleportService:TeleportToPlaceInstance(
									target.PlaceId,
									target.JobId,
									LocalPlayer
								)
							end)
							if not ok then
								warn("[AUTO REJOIN] teleport gagal:", teleportError)
								releaseSharedServerReservation(target)
								state.TargetServer = nil
								state.NextAttemptAt = os.clock() + TELEPORT_DELAY_SECONDS
							elseif target.Attempts >= 2 then
								-- Teleport tidak error tetapi JobId tidak berpindah; lepaskan reservasi.
								warn("[AUTO REJOIN] target tidak merespons; mencoba server berikutnya")
								releaseSharedServerReservation(target)
								state.TargetServer = nil
								state.NextAttemptAt = os.clock() + TELEPORT_DELAY_SECONDS
							end
						elseif searchesWithoutTarget >= 4 then
							-- Jangan gunakan Teleport(PlaceId) karena memilih server acak
							-- tanpa memeriksa shared history akun lain.
							searchesWithoutTarget = 0
							state.NextAttemptAt = os.clock() + SERVER_BROWSER_RETRY_SECONDS
							warn("[AUTO REJOIN] Belum ada server bebas dari shared cooldown; menunggu lalu mencari lagi.")
						else
							state.NextAttemptAt = os.clock() + 3
						end
					end
					task.wait(0.2)
				end
				state.FreshServerWorkerRunning = false
			end)
		end

		-- Jangan tekan Retry Roblox karena tombol itu dapat menyambungkan ulang
		-- ke JobId yang sama tanpa melewati shared cooldown. Pilih target acak baru
		-- melalui Cloudflare shared pool untuk semua akun.
		local function recoverConnectionPrompt(reason)
			clearNormalHopPending()
			if state.PromptRecoveryRunning or not state.Alive then
				return
			end

			state.PromptRecoveryRunning = true
			state.Rejoining = true
			warn("[AUTO REJOIN] connection prompt; memilih server acak dari shared history:", reason or "unknown")

			task.spawn(function()
				task.wait(0.5)
				state.PromptRecoveryRunning = false
				if state.Alive and game.JobId == state.JobId then
					startFreshServerWorker("Connection prompt - shared random server")
				end
			end)
		end

		local function handleConnectionSignal(reason)
			local prompt = findConnectionPrompt()
			if prompt then
				recoverConnectionPrompt(reason)
			else
				-- Kick/disconnect tertentu tidak membuat prompt yang dapat diklik.
				startFreshServerWorker(reason)
			end
		end

		local function watchErrorPrompt(prompt, newlyAdded)
			if state.WatchedPrompts[prompt] then
				return
			end
			state.WatchedPrompts[prompt] = true

			if prompt:IsA("GuiObject") then
				trackConnection(prompt:GetPropertyChangedSignal("Visible"):Connect(function()
					if state.Alive and isVisible(prompt) then
						local promptText = collectPromptText(prompt)
						local matched = containsConnectionError(promptText)
						if matched then
							recoverConnectionPrompt("ErrorPrompt terlihat")
						end
					end
				end))
			end

			task.defer(function()
				if state.Alive and prompt.Parent and (newlyAdded or isVisible(prompt)) then
					local promptText = collectPromptText(prompt)
					local matched = containsConnectionError(promptText)
					if matched then
						recoverConnectionPrompt("ErrorPrompt terdeteksi")
					end
				end
			end)
		end

		-- Listener langsung pada promptOverlay.
		task.spawn(function()
			local coreGui
			for _ = 1, 30 do
				if not state.Alive then
					return
				end
				coreGui = resolveCoreGui()
				if coreGui then
					break
				end
				task.wait(1)
			end

			if not coreGui then
				warn("[AUTO REJOIN] CoreGui tidak bisa diakses; memakai GuiService/polling")
				return
			end

			local promptGui
			pcall(function()
				promptGui = coreGui:FindFirstChild("RobloxPromptGui")
					or coreGui:WaitForChild("RobloxPromptGui", 30)
			end)
			if not promptGui or not state.Alive then
				warn("[AUTO REJOIN] RobloxPromptGui tidak ditemukan; memakai polling")
				return
			end

			local promptOverlay = promptGui:FindFirstChild("promptOverlay")
				or promptGui:WaitForChild("promptOverlay", 30)
			if not promptOverlay or not state.Alive then
				warn("[AUTO REJOIN] promptOverlay tidak ditemukan; memakai polling")
				return
			end

			trackConnection(promptOverlay.DescendantAdded:Connect(function(descendant)
				if descendant.Name == "ErrorPrompt" or descendant:IsA("GuiButton") then
					watchErrorPrompt(descendant, true)
				end
			end))

			local existingPrompt = promptOverlay:FindFirstChild("ErrorPrompt", true)
			if existingPrompt then
				watchErrorPrompt(existingPrompt, false)
			end
			print("[AUTO REJOIN] prompt watcher ready")
		end)

		-- Polling menutup race ketika ErrorPrompt sudah ada sebelum listener aktif.
		task.spawn(function()
			while state.Alive and game.JobId == state.JobId do
				local prompt, promptText = findConnectionPrompt()
				if prompt then
					recoverConnectionPrompt(
						"polling: " .. tostring(promptText or ""):sub(1, 120)
					)
				end
				task.wait(0.5)
			end
		end)

		-- ErrorMessageChanged menangkap 279 meskipun layout CoreGui berubah.
		pcall(function()
			trackConnection(GuiService.ErrorMessageChanged:Connect(function()
				task.defer(function()
					local message = ""
					pcall(function()
						message = GuiService:GetErrorMessage()
					end)
					local matched, lower = containsConnectionError(message)
					if matched then
						task.wait(0.2)
						handleConnectionSignal("GuiService: " .. lower:sub(1, 140))
					end
				end)
			end))
		end)

		-- Deteksi dari log Roblox, termasuk Error Code 279.
		pcall(function()
			trackConnection(LogService.MessageOut:Connect(function(message)
				local matched, lower = containsConnectionError(message)
				if matched then
					task.defer(function()
						task.wait(0.2)
						handleConnectionSignal("log: " .. lower:sub(1, 140))
					end)
				end
			end))
		end)

		trackConnection(LocalPlayer.AncestryChanged:Connect(function(_, parent)
			if not parent then
				if isNormalHopPending() then
					print("[AUTO REJOIN] AncestryChanged diabaikan; normal hop sedang berjalan.")
				else
					startFreshServerWorker("LocalPlayer dikeluarkan")
				end
			end
		end))

		trackConnection(PlayersService.PlayerRemoving:Connect(function(player)
			if player == LocalPlayer then
				if isNormalHopPending() then
					print("[AUTO REJOIN] PlayerRemoving diabaikan; normal hop sudah dimulai.")
				else
					startFreshServerWorker("PlayerRemoving")
				end
			end
		end))

		-- Kegagalan teleport asynchronous: buang target lama dan pilih JobId lain.
		trackConnection(TeleportService.TeleportInitFailed:Connect(function(player, teleportResult, errorMessage)
			if player ~= LocalPlayer then
				return
			end

			if state.TargetServer then
				releaseSharedServerReservation(state.TargetServer)
			end
			local normalPending = globalEnvironment.__UNDERAP_NORMAL_HOP_PENDING
			if type(normalPending) == "table" and normalPending.TargetJobId then
				releaseSharedServerReservation({
					JobId = normalPending.TargetJobId,
					PlaceId = normalPending.PlaceId,
				})
			end
			warn(
				"[AUTO REJOIN] TeleportInitFailed:",
				tostring(teleportResult),
				tostring(errorMessage or "")
			)
			clearNormalHopPending()
			state.TargetServer = nil
			state.Rejoining = true
			if teleportResult == Enum.TeleportResult.Flooded then
				state.NextAttemptAt = os.clock() + 15
			else
				state.NextAttemptAt = os.clock() + TELEPORT_DELAY_SECONDS
			end
			startFreshServerWorker("TeleportInitFailed")
		end))

		print("[AUTO REJOIN 267/277/279] loaded v" .. AUTO_REJOIN_VERSION)
	end
end


--==================================================
-- RUN
--==================================================

if not ensureRelayAccessKey() then
    warn("[WEBHOOK RELAY] Access Key belum dimasukkan. Scanner tetap berjalan, tetapi webhook dan shared server history tidak tersedia.")
else
    local sharedMarked, sharedMarkError = markSharedServerVisited(game.PlaceId, game.JobId)
    if sharedMarked then
        print("[SERVER HISTORY] Server saat ini tercatat di shared pool selama 25 menit.")
    else
        warn("[SERVER HISTORY] Gagal mencatat server ke shared pool:", tostring(sharedMarkError))
    end
end

scan()
