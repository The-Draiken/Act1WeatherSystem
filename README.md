# Act 1 Weather System

**A full day cycle and living weather for Baldur's Gate 3, Act 1.**

The sky, sun, moon and grading change **instantly** wherever you stand, in every Act 1 outdoor area, with no loading screen or area change needed. Rain, storms and fog now also affect gameplay: people get Wet, fires go out, puddles form, lightning strikes, and the night actually hides you.

Act 1 Weather System grew out of Act 1 Night Mode.

---

## Features

### 8 times of day
| Period | Look |
|---|---|
| **Dawn** | Cool blue light before sunrise. The stars fade and the moon sets in the west. |
| **Morning** | A golden sky with a low warm sun rising in the east and the Earth hanging in the west. |
| **Day** | The game's own daylight, exactly as Larian made it. |
| **Afternoon** | A low sun, an orange sky and long shadows, with the Night Mode moon rising. |
| **Evening** | A warm, lower sun with the Night Mode moon lighting the land (see *Feedback wanted* below). |
| **Night** | Act 1 Night Mode: a dark blue night under the big moon. |
| **Deep Night** | Act 3 Night Mode's darkness under the big moon. |
| **Deepest Night** | A near-black sky with the Earth overhead and low dark mist. |

- Set how long each part of the day lasts, in minutes. 0 skips it.
- Jump to any part of the day instantly from the settings menu.
- **Let time pass** can be switched off to freeze the time of day.
- A **short rest** moves the day on to the next part, and a **long rest** always ends at dawn. Both can be switched off.
- Indoor areas (buildings, caves, dungeons, the Underdark) follow the time of day gently, with no sky changes.
- Cutscenes, dreams, menus and camp are left alone.

### Weather
- **9 weathers:** Clear, Overcast, Drizzle, Rain, Heavy Rain, Storm, Mist, Fog, Heavy Fog.
- **Climates** decide how the weather changes on its own: Manual only, Mild, Temperate, Rainy, Stormy or Misty. Mist and fog are likelier around dawn and evening.
- Set any weather instantly from the menu, and set how long a weather lasts, in minutes.
- Rain and wind sounds, lightning flashes and thunder (each can be switched off).

### Rain that changes gameplay
- **Wet:** in Heavy Rain and Storms, everyone outside gets the game's own Wet condition: resistant to fire, double damage from lightning and cold, and held torches go out.
- **Torches:** torches carried outside go out in Rain, Heavy Rain and Storms (not Drizzle).
- **Fires:** in Heavy Rain and Storms, burning ground outside is put out, and braziers, campfires, bowls and wall torches go out. They stay out until someone relights them or you take a short or long rest. Puzzle fires are never touched.
- **Puddles:** rain leaves real water puddles around everyone outside. They only dry when it isn't raining, there's no mist or fog, and it's dawn to afternoon. Puddles follow the game's rules: lightning electrifies them and cold freezes them.
- **Lightning strikes:** during Storms, lightning can strike creatures outside near you, as in the original Baldur's Gate games. Strikes never happen during dialogue or cutscenes, never at camp, and never make anyone hostile. Story-important characters, children and traders are protected. You can limit strikes to your own party, choose the damage (2d6 up to 4d10) and how often they hit, and allow or forbid them in combat.
- **Indoors stays dry:** the mod uses the game's own indoor zones to tell who is outside, so nobody gets rained on inside a house or cave. A **Where am I?** button shows whether the game thinks you're outside.

### Night darkness hides people
At Night, Deep Night and Deepest Night, anyone in shade is **Heavily Obscured** and anyone in open ground is **Lightly Obscured**, like Act 1 Night Mode. Torches and other light sources still reveal people near them. This can be switched off.

### Options
- **Lighter shadows:** brightens the shade during the daytime periods, for players who prefer shadows that are never close to black.
- **Dimmer evening moon:** makes the moon's light in the Evening about a third dimmer (see below).

---

## Feedback wanted: Evening

I'm still not sure Evening is right, and I'd really like to hear what you think before I change it.

- **Moon brightness:** right now the Night Mode moon lights the land at Evening. The **Dimmer evening moon** switch is there so you can compare the current brightness with a dimmer version. Please tell me which you prefer.
- **Sky colour:** I'm considering a **purple evening sky**. Would you like that, or do you prefer it as it is?

Comments, screenshots and suggestions are very welcome.

---

## Requirements
- [BG3 Script Extender](https://github.com/Norbyte/bg3se)
- [Mod Configuration Menu (MCM)](https://www.nexusmods.com/baldursgate3/mods/9162) for the settings menu and buttons

## Installation
1. Install the Script Extender and MCM.
2. Install Act 1 Weather System with your mod manager and enable it.
3. Load a save. The settings are in MCM under **Act 1 Weather System**.

**Coming from Act 1 Night Mode?** Act 1 Weather System replaces it; don't run both. Saves made with the old Night Mode are converted automatically: your current night phase carries on as the matching part of the day.

## Compatibility
- Works with mods that add or replace lighting in other acts. Only Act 1 areas are changed.
- Built to work alongside **Skies of Faerûn / World Atmosphere Controller**, whose presets several looks are based on. Using both at the same time on the same area isn't recommended.
- **Just a better torch** works fine together with this mod.
- Invisibility: in heavy rain, the game's own Wet condition reveals invisible characters. That's the game's rule, so mods that change invisibility decide how it behaves.

## Known limitations
- Changes between parts of the day are instant rather than gradual.
- Rain sounds can sometimes be heard inside buildings in the main Act 1 map.
- Torch brightness by time of day isn't included yet.

## Credits
- **Act 1 Night Mode** and **Act 3 Night Mode**: the night, deep night and moon looks.