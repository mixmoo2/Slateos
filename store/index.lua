-- Slate OS Store catalogue.
--
-- This file is fetched by the Store app. File paths may be relative to this
-- folder or full URLs. Update size/checksum whenever an app changes.
-- The app URLs below are pinned to an immutable commit so a cached copy of an
-- older file cannot be paired with a newer catalogue entry.
return {
  format = 1,
  name = "Slate OS Store",
  updated = "2026-11-28",
  apps = {
    {
      id = "clock",
      name = "Clock",
      version = "1.0.0",
      description = "A large clock with today's date.",
      file = "https://raw.githubusercontent.com/mixmoo2/Slateos/cf204ad/store/apps/clock.lua",
      size = 1041,
      checksum = "2cecd852f9b57bbc",
    },
    {
      id = "dice",
      name = "Dice",
      version = "1.1.0",
      description = "Roll the full D&D set: d4, d6, d8, d10, d12, d20 and d100.",
      file = "https://raw.githubusercontent.com/mixmoo2/Slateos/cf204ad/store/apps/dice.lua",
      size = 1749,
      checksum = "0704daeba5bfcc77",
    },
    {
      id = "blackjack",
      name = "Blackjack",
      version = "1.2.1",
      description = "Diamond bets, cardinal seats and a touch monitor table.",
      file = "https://raw.githubusercontent.com/mixmoo2/Slateos/cf204ad/store/apps/blackjack.lua",
      size = 27213,
      checksum = "c62bceb61afa4992",
    },
    {
      id = "roulette",
      name = "Roulette",
      version = "1.1.1",
      description = "Spin a European wheel with diamond bets and 1-4 seats.",
      file = "https://raw.githubusercontent.com/mixmoo2/Slateos/cf204ad/store/apps/roulette.lua",
      size = 23252,
      checksum = "d8def978b2a085fa",
    },
    {
      id = "poker",
      name = "Poker",
      version = "1.1.1",
      description = "Online 5-card draw and 7-card stud with diamond bets.",
      file = "https://raw.githubusercontent.com/mixmoo2/Slateos/cf204ad/store/apps/poker.lua",
      size = 29610,
      checksum = "53553841485da3dd",
    },
    {
      id = "battleship",
      name = "Battleship",
      version = "1.0.2",
      description = "Online two-player Battleship over Slate Web.",
      file = "https://raw.githubusercontent.com/mixmoo2/Slateos/cf204ad/store/apps/battleship.lua",
      size = 16669,
      checksum = "2ff203ab8b147507",
    },
    {
      id = "chess",
      name = "Chess",
      version = "1.0.2",
      description = "Online two-player Chess over Slate Web.",
      file = "https://raw.githubusercontent.com/mixmoo2/Slateos/cf204ad/store/apps/chess.lua",
      size = 25451,
      checksum = "691244ca2c82f80c",
    },
    {
      id = "printshop",
      name = "Print Shop",
      version = "1.1.0",
      description = "Build a chest-fed printer and print colour paintings and posters in passes.",
      file = "https://raw.githubusercontent.com/mixmoo2/Slateos/cf204ad/store/apps/printshop.lua",
      size = 36980,
      checksum = "46236c23a453249d",
    },
  },
}
