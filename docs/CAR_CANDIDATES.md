# Car models (searched 2026-12-04, downloaded 2026-12-09)

Every car in the game is a free Sketchfab download under **CC Attribution (CC-BY 4.0)**. That licence allows commercial use if we credit the author.
I read each author's description and excluded any model that says it was taken from a game or a game mod (GTA, Forza, NFS, CSR2, Project CARS, Assetto Corsa, BeamNG, bus simulators).
I also excluded any model whose own files carry stricter terms than the Sketchfab tag. Those uploads carry licences the uploader had no right to give.

**Downloads:** `assets_src/sketchfab/<class>/<car>/`. This folder is gitignored, so only this machine has the files.
Each folder has a `LICENCE.json` recording the Sketchfab id, name, author, licence, page link, download date and the author's description as they were at download time.

**Interior:** our pipeline replaces the interior anyway. What it needs is **see-through glass** and a hollow body.

**Status:** IN USE = converted and in the game; GOT = downloaded and waiting for conversion; BACKUP = use if a pick fails conversion; NO = checked and rejected.

## Economy (5)

| Status | In game | Model | Author | Tris | Notes |
|---|---|---|---|---|---|
| IN USE | Pacer Sedan (starter) | [[FREE] Nissan Versa 1.8 SL 2010](https://sketchfab.com/3d-models/free-nissan-versa-18-sl-2010-3745e5e9b3ef4bacb1a9476b5f15c2c6) | Velrifea | 17k | No interior (our kit replaces it). Two badge parts named `52862_Nissan_Tiida_2010` came from another model; conversion removes both. The photo textures are not used. |
| GOT | Lumo Hatch | [Skoda Felicia w/ Basic Interior (1998 Facelift)](https://sketchfab.com/3d-models/skoda-felicia-w-basic-interior-1998-facelift-1ff62fd01ecb4dd8bd01fd098b499c05) | SimonStrikesBack | 35k | Made by the author in Blender. Source is a .blend. |
| GOT | Mareva Saloon | [Renault Logan 2004](https://sketchfab.com/3d-models/renault-logan-2004-e4f9463f6e004b90bb977d12f6375b9c) | goooddenis | 33k | Made in Maya. The rust is only texture, which our paint replaces. |
| GOT | Sprite Type-S | [Honda Civic Type R -98 (Free Asset)](https://sketchfab.com/3d-models/honda-civic-type-r-98-free-asset-b9604dd71c6546ec842702682019492a) | tiedtke | 238k | Remodel of a widebody Civic by Louweee___ (also CC-BY), so credit both. |
| GOT | Kaze Sedan | [Honda Civic 2022 (Free Download)](https://sketchfab.com/3d-models/honda-civic-2022-free-download-d5ca29a5d2f341b691118ffb5560b19b) | ngon_3d | 63k | The FBX imports with its parts spread out (exploded view), so conversion must reset object transforms. 18 of its 21 textures are missing, which doesn't matter because we repaint. |
| BACKUP | – | [Skoda Octavia](https://sketchfab.com/3d-models/skoda-octavia-af57731baf6647f2a58364c1b3dbccba) | barking_dogo | 93k | |
| BACKUP | – | [Generic Sedan Car](https://sketchfab.com/3d-models/generic-sedan-car-58c33766470d46e7b2aed542650494e5) | mmcworks | 113k | No brand at all. |
| NO | – | 2006 Honda Fit GD3 (kusuma844) | | | Solid black windows. |
| NO | – | Nissan Micra (Atlasmodels) | | | No interior; a background prop. |

## Comfort / SUV (5)

| Status | In game | Model | Author | Tris | Notes |
|---|---|---|---|---|---|
| GOT | Trailo | [2015 Hyundai Tucson](https://sketchfab.com/3d-models/2015-hyundai-tucson-7674a3bd168a451daf73fc0a33d39589) | razor24 | 33k | Made in Blender. The quick preview shows mostly transparent panels, so the material roles need checking at conversion. |
| GOT | Nordvik Estate | [Volvo V60 Polestar (2013)](https://sketchfab.com/3d-models/volvo-v60-polestar-2013-504ce39150fe49c7979f702d5f0f8580) | myedsu | 53k | 'I made in Blender'. |
| GOT | Volta Q | [MMC Generic Small SUV Car](https://sketchfab.com/3d-models/mmc-generic-small-suv-car-5db696c6ed5d4bdc87905c1040fa072a) | mmcworks | 167k | No brand. Rough interior; engine and chassis are dropped by the pipeline. Replaces the Audi Q4 (see Not allowed). |
| IN USE | Ostra E | [Mersedes-Benz E-class w212](https://sketchfab.com/3d-models/mersedes-benz-e-class-w212-820387a848a8449eb6565ff35e74388a) | BlackSnow02 | | One of the three pipeline reference cars. |
| GOT | Bastion X | [2011 Dacia (Renault) Duster](https://sketchfab.com/3d-models/2011-dacia-renault-duster-30bc2e09de66426bb67be72c95fa2476) | razor24 | 38k | 'Made in Blender 2.79'. Same author and file layout as the Tucson. Replaces the Jeep Trackhawk (see Not allowed). |
| BACKUP | – | [Cadillac XT6 Luxury 2023 (free)](https://sketchfab.com/3d-models/cadillac-xt6-luxury-2023-free-b6a0be0c32e343b4812ec47660142824) | 3dshowroom | 200k | Origin not stated. |
| NO | – | Mercedes-Benz G-Class G63 AMG (pranav27) | | | Origin unclear. |
| NO | – | [2022 Audi Q4](https://sketchfab.com/3d-models/2022-audi-q4-9458517778a34458b16194cca6f39e1d) (Res1n) | | 462k | No windshield or side-window glass (open cabin); the converter needs real glass. Replaced on 2026-12-11. |
| NO | – | 2019 Skoda Karoq, 2015 Toyota Fortuner (BHP3D) | | | Re-exports of other people's GTA San Andreas mods. |
| NO | – | 2023 Nissan X-Trail 4x4-i (ddiaz-design) | | | Based on someone else's 3D Warehouse model. |

## Vintage (5)

| Status | In game | Model | Author | Tris | Notes |
|---|---|---|---|---|---|
| GOT | Stalwart 38 | [ZIS-101A Sport (1938)](https://sketchfab.com/3d-models/zis-101a-sport-1938-a361c0f7b7e041fc8f3437a5cbec681a) | comrade1280 | | 'The interior is fully made up by me'. |
| GOT | Sakura 240 | [[FREE] Datsun 280Z](https://sketchfab.com/3d-models/free-datsun-280z-0789ab2ece9442de94b3c41595e0ecbd) | TinoD2 | 107k | Replaces the 240Z from the pack (see Not allowed). |
| GOT | Kessel 88 | [[FREE] BMW M3 E30](https://sketchfab.com/3d-models/free-bmw-m3-e30-ac3c7013434e403e8faff87948caf422) | TinoD2 | | Source is a .blend. |
| GOT | Ember 455 | [Phoenix 455 '71 - Low poly model](https://sketchfab.com/3d-models/phoenix-455-71-low-poly-model-955edc733c6d44fabc0ad7c246a15896) | DanielZhabotinsky | | A fictional car. 'I unconditionally give you permission to use this model…'. |
| GOT | Stallion 67 | [1967 Ford Mustang Fastback - 4096px²](https://sketchfab.com/3d-models/1967-ford-mustang-fastback-4096px2-02933292f4d64a52a9bec5923e24b0af) | mark-peters | | The author says it has no interior or underside, so it is a good fit for our interior kit. |

## Luxury (5)

| Status | In game | Model | Author | Tris | Notes |
|---|---|---|---|---|---|
| GOT | Gourami | [Gourami - Luxury Saloon](https://sketchfab.com/3d-models/gourami-luxury-saloon-bf29aca039c447ab913608e3f6818875) | ministephen | 108k | The author's own fictional car. The file includes a display stand, which conversion removes. |
| GOT | Liberty V | [Cadillac CT5 - 2020](https://sketchfab.com/3d-models/cadillac-ct5-2020-342a503c89414637989663f6b72760fe) | vladivpg | 323k | The flags and ground plane in the file are separate props, which conversion removes. |
| DROPPED | Kessel S5 | [2018 Bmw M5 F90](https://sketchfab.com/3d-models/2018-bmw-m5-f90-5478e978bd634337adc8e3dc413fbfa3) | Res1n | 259k | Dropped: a game rip (see Not allowed). |
| GOT | Regent S | [2005 Jaguar XJ6 TDVi (X350)](https://sketchfab.com/3d-models/2005-jaguar-xj6-tdvi-x350-030d2d750085459aa169e6a187d4c37a) | ministephen | 129k | Made from scratch from blueprints and photos. Replaces the Maybach 2022 (mpgs.studio): its glass roof broke the cabin measurement, and its files point at another person's work folder, so its origin was unclear. |
| GOT | Ashcombe | [Rolls Royce Ghost](https://sketchfab.com/3d-models/rolls-royce-ghost-1f614e803fc24946b83bdc2dd9926d62) | kurojishi | 256k | Made in Maya and Substance. Uses the glTF download because the source is .dae, which Blender 5 no longer imports. |
| BACKUP | – | [Mercedes S-class](https://sketchfab.com/3d-models/mercedes-s-class-8095e37cc664438d9e0995481280da97) | sipanbareyan | 152k | |

## Super (4)

| Status | In game | Model | Author | Tris | Notes |
|---|---|---|---|---|---|
| GOT | Lithe S | [LOTUS ÉLISE](https://sketchfab.com/3d-models/lotus-elise-75e9045ac1af4cdbb69318108c81edfd) | sa3d | 435k | From blueprints. 'Free for commercial use, no attribution required' (we credit anyway). The file includes a large studio cylinder, which conversion removes. |
| GOT | Falke GT | [Porsche 911 GT3](https://sketchfab.com/3d-models/porsche-911-gt3-78d5c47ab2554c2592b7e499179a0792) | ChevroletSS | 239k | The author's first model. All 33 textures are missing; we repaint. |
| GOT | Apex R | [Audi R8](https://sketchfab.com/3d-models/audi-r8-e17e438f076f4427a58d93aa779edaed) | realwallon | 447k | 'Feel free to use the model however you'd like'. |
| GOT | Vireo P | [Dodge Viper, 2010](https://sketchfab.com/3d-models/dodge-viper-2010-feb6d7152f23488a96e23ed34e29c3b9) | dixmp3 | 150k | The author's first model. Its lamp textures are stock photos, so only the geometry is used (lamps get flat colours, as on every car). Replaces the Ferrari 488 Pista Widebody, whose fender flares are flat single plates. |
| BACKUP | – | [Honda NSX 1990](https://sketchfab.com/3d-models/honda-nsx-1990-1cc15628a00a4739a6b6c01128927c8d) | Lexyc16 | 101k | |

## Police and traffic

| Status | Use | Model | Author | Notes |
|---|---|---|---|---|
| GOT | Police car | [Phoenix 455 '71 Interceptor - Low poly model](https://sketchfab.com/3d-models/phoenix-455-71-interceptor-low-poly-model-fbd5b96599944932a71fc8c81291253c) | DanielZhabotinsky | 27k tris. The police version of the Ember 455, a fictional car. |
| GOT | Traffic | [Fairheaven LT '80 - Low poly model](https://sketchfab.com/3d-models/fairheaven-lt-80-low-poly-model-e2678da920cc4be68dbc193727919ffb) | DanielZhabotinsky | Fictional. |
| GOT | Traffic | [Generic passenger car pack](https://sketchfab.com/3d-models/generic-passenger-car-pack-20f9af9b8a404d5cb022ac6fe87f21f5) | comrade1280 | Under 8k tris each, no real brands. |

## Not allowed

Do not use these, even though some sit in the packs or carry a CC tag on Sketchfab:

| Model | Why |
|---|---|
| Datsun 240Z (pack) | NonCommercial or unclear licence |
| Ace Rafato (pack) | NonCommercial or unclear licence |
| Dodge Charger police (pack) | NonCommercial or unclear licence |
| Bugatti La Voiture Noire (pack) | NonCommercial or unclear licence |
| Maserati MC20 (pack) | NonCommercial or unclear licence |
| BMW i8 (pack) | NonCommercial or unclear licence |
| Mercedes-Maybach Vision 6 (pack) | NonCommercial or unclear licence |
| 2018 BMW M5 F90 (Res1n) | Tagged CC-BY, but its parts and materials carry a racing game's asset names ('M5CompetitionReward_2019', '_Max' LOD suffixes, 'M_CarPaint_Trim_CarbonA_Max'): a game rip, not the uploader's own work. Found during conversion. |
| McLaren P1 (NodeStar) | The description says 'Model From Asseto Corsa', a game rip. |
| BMW X7 M60i (koelkastasbers) | Free Standard licence, and the description says it 'came from a beamng mod'. **Kept only as an internal pipeline test car** (`lux_bmw_x7`); never publish it. |
| Jeep Grand Cherokee Trackhawk (David_Holiday) | Tagged CC-BY on Sketchfab, but the readme inside the download says 'FREE FOR PRIVATE USE … DO NOT … distribute this model in any form'. The uploader is not the original author. |

## Credits (in-game Credits screen and the game description)

Form: `"<model name>" by <author> (sketchfab.com/<author>), CC BY 4.0, modified (repainted, debadged, new interior).`
Every car is modified in the same way, so the list below states it once.

All car models are CC BY 4.0 and modified (repainted, debadged, new interior):

- "[FREE] Nissan Versa 1.8 SL 2010" by Velrifea (sketchfab.com/Velrifea)
- "Skoda Felicia w/ Basic Interior (1998 Facelift)" by SimonStrikesBack (sketchfab.com/SimonStrikesBack)
- "Renault Logan 2004" by goooddenis (sketchfab.com/goooddenis)
- "Honda Civic Type R -98 (Free Asset)" by tiedtke (sketchfab.com/tiedtke), based on a model by Louweee___ (sketchfab.com/Louweee___)
- "Honda Civic 2022 (Free Download)" by ngon_3d (sketchfab.com/ngon_3d)
- "2015 Hyundai Tucson" by razor24 (sketchfab.com/razor24)
- "Volvo V60 Polestar (2013)" by myedsu (sketchfab.com/myedsu)
- "MMC Generic Small SUV Car" by mmcworks (sketchfab.com/mmcworks)
- "Mersedes-Benz E-class w212" by BlackSnow02 (sketchfab.com/BlackSnow02)
- "2011 Dacia (Renault) Duster" by razor24 (sketchfab.com/razor24)
- "ZIS-101A Sport (1938)" by comrade1280 (sketchfab.com/comrade1280)
- "[FREE] Datsun 280Z" by TinoD2 (sketchfab.com/TinoD2)
- "[FREE] BMW M3 E30" by TinoD2 (sketchfab.com/TinoD2)
- "Phoenix 455 '71 - Low poly model" by DanielZhabotinsky (sketchfab.com/DanielZhabotinsky)
- "1967 Ford Mustang Fastback - 4096px²" by mark-peters (sketchfab.com/mark-peters)
- "Gourami - Luxury Saloon" by ministephen (sketchfab.com/ministephen)
- "Cadillac CT5 - 2020" by vladivpg (sketchfab.com/vladivpg)
- "2005 Jaguar XJ6 TDVi (X350)" by ministephen (sketchfab.com/ministephen)
- "Rolls Royce Ghost" by kurojishi (sketchfab.com/kurojishi)
- "LOTUS ÉLISE" by sa3d (sketchfab.com/sa3d)
- "Porsche 911 GT3" by ChevroletSS (sketchfab.com/ChevroletSS)
- "Audi R8" by realwallon (sketchfab.com/realwallon)
- "Dodge Viper, 2010" by dixmp3 (sketchfab.com/dixmp3)
- "Phoenix 455 '71 Interceptor - Low poly model" by DanielZhabotinsky (sketchfab.com/DanielZhabotinsky), police car
- "Fairheaven LT '80 - Low poly model" by DanielZhabotinsky (sketchfab.com/DanielZhabotinsky), traffic
- "Generic passenger car pack" by comrade1280 (sketchfab.com/comrade1280), traffic

Real car names are trademarks of their makers. In the game every car is debadged and renamed, and the credits name the model files only.
