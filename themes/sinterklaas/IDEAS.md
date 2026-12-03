# Sinterklaas theme: ideas and how it works

The idea list with status is in [ideas.csv](ideas.csv): character, idea, status, how, preview key.

## Cast rules

- **No text balloons** (all themes; René 2026-12-03): only lines René asks for. Allowed: the joke
  "Zelfs de Waterlinie houdt de stoomboot niet tegen!", shown in the visitor's chosen language.
- **One Sint on screen at a time**, in any form (on foot, on Ozosnel, on the boat, on the balcony).
  Pieten may be several, with caps like Halloween's.
- Pieten are **roetveegpieten**: ordinary skin with a few soot smudges. No blackface, red lips, earrings or caricature.
- Sint: red robe and cape, white beard, red mitre with a gold cross, golden crozier.
- Ozosnel, the white horse (Quaternius CC0). `horse.py --plain` gives it without the saddle cloth (St Maarten can use it).

## Preview (kiosksim)

Run off the main screen:

    setsid Xvfb :92 -screen 0 1920x1080x24 &
    DISPLAY=:92 KIOSKSIM_VO="gpu --gpu-context=x11egl" KIOSKSIM_DIR=/tmp/kiosksim-sint \
      KIOSK_SPRITE_CACHE=/tmp/kiosksim-sint/cache tools/kiosksim/run.sh &
    KIOSKSIM_DIR=/tmp/kiosksim-sint KIOSKSIM_THEME=sinterklaas python3 tools/kiosksim/drive.py 5 idle 3

Keys: `1`..`9` set the level, `0` back to the calendar, `v` idle/video, `s` brings the performers (Sint, Pieten, Sint on the horse) now.

## Levels

- 1+: a shoe with a carrot, now and then a chocolate letter (bottom corners).
- 1-4: one Piet now and then; 3+: Sint on foot; 2+: Sint on his horse; 3+: presents in a corner.
- 4+: (no falling pepernoten - René 2026-12-03: only Pieten toss them; they lie a while, some stay, kids pick them up); 5+: a second Piet.
- 8: presents in both corners, everyone more often.

## Rebake

    # models and PYTHONPATH (numpy for the glTF importer): see the headers of horse.py and kaykit.py
    blender -b -P tools/bake/kaykit.py -- tools/bake/recipes/sint.json themes/sinterklaas/anim/sint
    blender -b -P tools/bake/kaykit.py -- tools/bake/recipes/piet.json themes/sinterklaas/anim/piet
    python3 tools/bake/piet_variants.py            # piet_b, piet_c, piet_d recipes
    blender -b -P tools/bake/horse.py -- themes/sinterklaas/anim [384] [--plain]
    blender -b -P tools/bake/kaykit.py -- tools/bake/recipes/sint_ride.json ~/.cache/kioskplayer/bake/sint_ride 443
    python3 tools/bake/ride.py tools/bake/recipes/sint_horse.ride.json themes/sinterklaas/anim/sint_horse
    python3 tools/bake/quantize.py themes/sinterklaas/anim/<dir>

Props (shoe, presents, letter, pepernoten) are AI images (homeai, project kiosk-sinterklaas, job 22fe3a1a80db), trimmed to their alpha.

## Calendar days (themes/events.json)

- **sinterklaas-telescope** (the day before the arrival, 2026-11-13, level 5, `own_only`): only the telescope -
  a child with a spyglass sees the steamboat on the horizon in a round view (tools/bake/spyglass.py). Preview: Ctrl+F12.
- **sinterklaas-intocht** (2026-11-14, level 6): the arrival tour in themes/sinterklaas.lua. Harbour: crowd on the
  quay, the steamboat (tools/bake/boat.py: boat_full / boat_sint2 / boat_sint1 / boat_empty, the same canvas) sails
  in - sometimes its engine dies and the Monteurpiet swims out and bangs it going again, sometimes it overshoots
  and goes astern - Pieten jump ashore (one sometimes off the stern into the water), Sint down the gangplank,
  pepernoten, on to the town hall (Sint on the balcony) and the shop (sign lettering by the engine: `shop_sign`).
  On several screens each stage goes to the screen next door; on one, one after the other. The regular Sint/Piet
  performers and the presents stay off that day (`not_events`). Preview: Ctrl+F11 (harbour), Alt+F11 (town hall),
  Alt+F12 (shop). Sim: `KIOSKSIM_EVENT=sinterklaas-intocht` for drive.py.
- The arrival cast is small (unit 0.06, kids 0.042): sprites `*_s`; the telescope kids `kid_t*` are bigger.

## The Pieten: roles (to do)

Every Piet gets a role, each with its own behaviour and props. The base rule for all: **a Piet who meets a
child throws it candy**.

| role | what he does |
|---|---|
| Hulppiet | helps Sint: carries the staff, holds the horse, fetches the chair |
| Sukkelpiet | the clumsy one: falls in the water, drops the crate, trips over the shoe |
| Monteurpiet | the steamboat's mechanic, spanner (done: the breakdown) |
| Klimpiet | roofs and chimneys: down the (impossibly small) chimney, a present in the shoe |
| Pakjespiet | presents: hands them out, a sack on his back |
| Pepernotenpiet | throws handfuls of pepernoten |
| Paardenpiet | looks after Ozosnel, the carrots from the shoes |
| Boekpiet | carries the Big Book, opens it for Sint |
| Wegwijspiet | map and route, gets lost |
| Muziekpiet | a drum or trumpet in the parade |
| Bakpiet | pepernoten and speculaas, a baking tray |
| Rijmpiet | writes poems, says a rhyme |
| Slaappiet | dozes off anywhere |

## To do (ideas from Rene, 2026-11-11)

- Arrival: Pieten unload crates of oranges from the boat (one drops his: oranges rolling everywhere). Art: crate.
- Arrival: the rescue boat bringing the Monteurpiet (art in job cdb4fdbf234a) instead of swimming, now and then.
- Town hall and shop stages: their art (job 77f5461b268a); the stages run without it (no building) till then.
- From the arrival to 12-05, all screens: Sint rides on Ozosnel across the screens; gets off and on again;
  sits down in his chair (throne art) and reads from the Big Book (the Mage's Spellbook_open; a sit clip to
  bake: Sit_Chair_Idle); children come, sing to him, one sits on his lap, they get presents and unpack them
  (gift -> paper scraps -> a toy). Art in job 3a08a52d7955 (throne, books, gifts, toys, paper scraps).
- Shoe night (now and then, arrival .. 12-05): a child puts its shoe out with a carrot; Ozosnel comes by and
  eats the carrot; Sint or a Piet climbs into the (impossibly small) chimney and comes out at the bottom;
  a present in the shoe; the child comes back, finds it, cheers.
- Piet meets child: candy (everywhere, the base rule).

## Roadmap

1. Steamboat for the arrival (intocht): slides in along the bottom with smoke from the funnel, Sint on deck. Only on arrival day once the scheduler hands the sub-event to the engine.
2. A Piet throws pepernoten: a burst from the hand during the throw clip.
3. Chimney / roof edge: a Piet climbs up and drops a present.
4. Pakjesavond (5 Dec): a sack of presents, Pieten leave presents behind.
5. Polish (see ideas.csv).

## Ideas from Rene, 2026-12-03 (after the demo)

1. A kid walks by, takes off a shoe and leaves it. A small fireplace (one per screen, random spot) when
   there is one, the shoe goes by it; otherwise anywhere.
2. A kid with a carrot walks in, puts a shoe down, puts the carrot in.
3. Ozosnel without Sint walks by, sees the carrot, eats it.
4. Pieten strew pepernoten and candy.
5. Some pepernoten stay lying.
6. Fietspiet: a Piet on a bicycle comes by and gets a flat tyre from a pepernoot.
7. Saturday 12-05 (pakjesavond): all day, the full theme. Sunday 12-06: Sint leaves on the steamboat.
8. Interactions (any kid, any Piet/Sint): Piet meets kid -> throws candy; kid meets Sint -> the kid(s) sing;
   kid meets walking Sint -> sometimes a present, a happy kid; kid meets kid -> they swap a "surprise"
   (a crafted present with a rolled poem; no balloon).
9. A steamboat arrives (on ordinary days too); Pieten carry crates of oranges or presents off it.
10. Sunday 12-06, the departure: first Pieten carry sacks to the boat, one naughty kid in each. Naughty is
    shown, never said: the sack wriggles, the head pops out with a cheeky grin and tongue out, a slingshot
    sticking up; now and then one wriggles free and runs, its Piet after it. Then Sint boards and the boat
    sails off.
11. **Pieten: varied skin tones** (light, olive, brown, dark, East Asian - recognizable through skin tone and hair,
    never through caricature), mixed with the four outfits. Multicultural, quietly: no Piet type tied to one look.

Art job a37ab1f20e6d (homeai, 2026-12-03): carrot, candy, candy_one, fireplace, orange_crate, orange, surprise,
surprise_b, bicycle, poem. Earlier jobs (not yet picked): gift_a/b/c, toys, sack, chimney, paper_scraps, throne, books.
12. Any kid may pick up a pepernoot lying on the ground (~10% per pepernoot it passes).

Later (René, en passant): new calendar events for midwinter, midsummer and the equinoxes.
