# Pipeline lessons (cars first, the same rules for buildings and props)

These notes come from converting the first two player cars (X7 and E-Class). Read them before converting a new
model or building a generator. Each lesson pairs a mistake we made with the rule that prevents it.

## The one fact behind most bugs

**Roblox draws one side of each face.** Seen from behind, a face is invisible: it neither shows nor hides anything.
A body panel seen from inside the car is a hole to the sky. A part seen from outside through a seam is invisible
from that side too, and so on. Every tool that decides what someone sees must use this rule. That covers
generators, culling, audits and debug renders alike. Several of our bugs came from one step forgetting it, for
example treating the back of the headliner as something that hides the body behind it.

## Mistakes and the rules that replace them

| # | What went wrong | Rule from now on |
|---|---|---|
| 1 | We fixed each car's problems one by one, tuning numbers per model. | Fix the pipeline, never the car. A per-car value in `cars.json` is a last resort and needs a comment saying why. |
| 2 | The pillar trim was built from the driver's eye only, as a depth map. It looked right from the cockpit camera and broke into shards from every other seat. | Generated geometry must not depend on a viewpoint. The cabin liner is the boundary of the cabin's sealed air (`cabin_liner.py`), which is the same from every seat. |
| 3 | Copies of the source's own panels were flipped inward as "inner trim". The result was a light and dark patchwork with slivers, because source panels overlap, have gaps and face both ways. | Never reuse source panels as interior surfaces. Build one clean surface and cut it along the real outline. |
| 4 | Each new artifact got a patch: drop faces in front, move seal faces, remove backing faces, and so on. The patches interacted and created new artifacts. | When patches start piling up, stop and replace the method. Two patches on one generator is the signal. |
| 5 | We audited from one or two cameras. The user found the problems from the rear seats and by glancing sideways. | Audit from every seat. Review renders include `rearright`, `bleft`, `bright` and `roof`. The measured audit (rule 6) covers every direction from every seat. |
| 6 | We eyeballed renders, so the "done" decision depended on which views were rendered. | Measure. `interior_audit.py` casts 20k rays from each of nine eye points and reports **leaks** (seeing outside without glass) and **crumbs** (loose shards), with positions. It runs at the end of every conversion and prints a WARNING over the limits. On the cars the user rejected, the old pipeline scored 3.6 leaks and 3.3 shards per thousand rays. The new one scores under 1. |
| 7 | The B-pillar position was guessed from gaps between window triangles. On the X7 it was 1.3 studs off, which put the seatbelt in the middle of the window. | Measure with rays against the real surfaces, not mesh statistics. Triangle sizes are arbitrary. Print every measurement (`B pillar at y …, measured`) so a wrong one is visible in the log. |
| 8 | Thin kit parts such as seat belts counted as walls, and the liner wrapped each one in a pocket. | Volume operations ignore small parts. Anything under 1.5 sq studs is not a wall (`SMALL_COVER`). |
| 9 | Decisions taken from one sight line flip at shallow angles. A glancing view finds body behind almost any point near a window edge. | Decide "window or pillar" straight out from the surface, which is the same for everyone. Use the occupants' eyes only to plug real holes. A hole seen by any seat must be closed. Dressing bare body gives way to keeping a window clear. |
| 10 | It was impossible to tell which generator made a bad face. | Tag every generated face with `src_tag` (liner, backing, seal, seal_inside, hole_plug). Render with `CC_PREVIEW_DEBUG=1` to colour faces by origin. Find a pixel's face with a camera probe. |
| 11 | Removing badges left holes in the paint, and small clear badge covers were dropped with them. | Close see-through holes in the shell (`fill_see_through_holes`). Turn small clear pieces into paint. Check with the outside QA sheet (magenta = hole). |
| 12 | A review camera sat inside the headliner and showed a line across the view. | Review cameras are clamped under the ceiling (`under_ceiling`). A strange line across one view is a camera fault until proven otherwise. |
| 13 | Joining and culling created loose crumbs after the crumb check had already run. | Run the debris cleanup after the last step that edits geometry, and connect pieces by shared edges, not single vertices. |
| 14 | A fix for one car broke the other. | Every change re-runs **both** reference cars. Compare QA totals, interior audit numbers and all 12 review views with the previous run. A number that got worse blocks the change. |
| 15 | A quick test harness ran on a finished car. It passed, but the real pipeline builds the liner before the window seals exist, so the cabin needed wider seam closing and the result failed. | A harness only speeds up iteration. The real conversion of both cars decides. Expect step order to matter, and make each step robust to what does not exist yet (the liner now seals wide, then hugs the body tightly). |
| 16 | Results were shown before the inside of the car had been checked. | Done means: outside QA clean, interior audit under its limits, all 12 views looked at (outside, cockpit, every seat, sideways glances, roof corners), and no WARNING in the log. |
| 17 | The audit put the E-Class driver's eye 0.15 studs under the roof lining and the rear eyes at a glass roof: heads through the roof. It reported leaks no player can see, and the liner was tuned for them. The eye height also changed once the liner existed. | Measuring points follow the same rules as the game: eyes stay `HEADROOM` (0.55) under whatever is above the seat, as the cockpit camera does. They ignore generated faces, so they are the same before and after each step. |
| 18 | Voxels at 0.04 studs filled the 0.1-stud gap under the E-Class rear headrests, so the pipeline thought the trunk was sealed off. The rear passengers saw into the bare trunk. | Voxels only shape surfaces. Any "can someone see through here" decision uses real mesh rays. |
| 19 | The liner stands 0.07 studs off the walls. At its edges a glancing view slipped into that standoff and saw the wall's back (the B-pillar top). | Every offset surface needs its edges closed. The liner gets skirts back to the wall, and it carries on 0.2 studs (`OVERLAP`) under any cover that hides it, so the two always overlap. |
| 20 | From outside, the cabin showed through the slot between the X7's rear glass and its roof lip. Darkening those cabin faces fixed the outside but left dark shards for the rear seats, because they see the same faces. | When outsiders and occupants see the same face, change neither: close the opening itself with a one-sided surface facing out (`close_glass_edge_slots`). |
| 20b | The first version of that strip still left the X7 line. It tested visibility from five guessed directions (all blocked by the roof lip), checked "cabin behind" along the glass normal (it hit the glass), and faced the glass's outside, while that slot opens backwards. | One-sided patches are tested and oriented with real sight lines: directions over the whole sphere that reach open air, then back along the same line. Each patch faces whichever side those sight lines come from. The X7 outside QA went from 640 to 46. |
| 21 | The headliner and interior colours were split face by face at the belt line, which left single triangles of the wrong colour as specks. | Colour borders on generated surfaces are smoothed: patches under 0.15 sq studs take the colour around them. |
| 22 | The cut planes that end the liner left a bare band along the floor wherever the source floor dips below the cut. | A cut plane is a modelling convenience, not a wall. The liner is kept along the bottom cut, and the ray-based edge cut decides where it shows. |
| 23 | The E-Class mirror base is a thin strip of body just behind the windshield edge. The "window or pillar" test saw body behind the glass there and lined it, which left a dark tongue hanging into the cockpit view. | A pillar is only a pillar if it is wide. Body found behind glass is lined only when it carries on for `BLACKOUT_W` (0.3 studs) on every side. Narrower strips stay as glass. |
| 24 | The cowl (between the dash top and the windshield) was lumpy. The defroster panel meant to close it was one coarse box that could not bend to the body, so the liner filled the leftover gap with blobs right in the driver's view. Smoothing the liner, there or everywhere, only moved the lumps and added creases. | Fix the cause, not the symptom: close a gap with a real part that fits, and the liner never forms there. Parts that must hug the body are sliced finely (the defroster every 0.2 studs) so containment can bend them. A generated surface should only fill what no designed part can. |
| 25 | The cowl's dark colour was chosen by a box, which also took the A-pillars' feet. The colour border climbed each pillar as a jagged diagonal. | Colour regions on generated surfaces follow what the surface is, not where it is: in the cowl strip, faces lying flat (`COWL_UP`) or looking straight back at the occupants (a patch on the dash front) take the dash colour. Pillars face sideways and keep the headliner colour down to the dash. |
| 27 | The colour border at the belt line was still a sawtooth across the E-Class parcel shelf, because each triangle took one colour from its centre height. Tagging flat sills dark as well (a third region rule) made door tops zigzag instead. | Cut a colour border into the surface (`bisect_plane` at the belt height) so it is a line, not triangle edges. More region rules only move a sawtooth around. |
| 28 | The X7's window sills crumpled. The kit's door cards were sized to a width measured against the source's own door panels, which a later step removes as hidden interior. The kit ended up 0.3-0.45 studs inboard of the real door, and the liner filled the gap with folds. | Measure against what will still exist when the part is used. The door line is measured again on the body and backing just before the kit is built (`door line measured on the body` in the log). A measurement taken before a step that deletes geometry is stale after it. |
| 29 | Moving the door cards out opened a 0.16-stud slot between the door top and the door panel. Behind it sat the kit's door skin, which faces the body (it backs the seams for outside viewers). The seam test counted any interior part as hiding the body, so the slot showed the bare door. | The one-sided rule at the top of this page, again in a new place: every test that asks "is this hidden" looks through back faces. `_seam_shows_body` now does, as `straight_out` already did. When adding a new test, check it against the one-sided rule before anything else. |
| 30 | The Versa (a hobby model) had its front wheels posed steered 27-31 degrees, one material for both front and rear lamps, and rims that were flat discs with the spokes only in a photo texture. | Normalise the pose, never per car: steered wheels are measured (main axis of the tyre's vertices) and turned straight. Role `lamp` splits a shared lamp material into head (front half) and tail. A rim with under 0.08 studs of relief is texture-only and is replaced by a modelled alloy (`alloy_rim`) at the same size. |
| 31 | In a car with no source interior, two fixes for its liner made the reference cars worse: ignoring "far" holes seen through the liner (E-Class leaks 0.28 -> 1.81) and an inside gasket strip around every glass edge. Both were reverted. | Rule 14 caught both: a fix tried on the new car only is a guess. The liner's eye-hole rule is still needed in cars with trim, so a change to it must keep both reference cars at their numbers. |
| 26 | The first ramped defroster made spikes all along the dash. The windshield base was taken as the front-most glass vertex per band, and bands with no base vertex picked one high up the glass. | Lesson 7 again: measure with rays against the surface, never from vertices. Check a new measurement's printed value: a 0.89-stud "lift" on a nearly level windshield base was the warning. |
| 32 | The starter's boot floor leaked because the liner's rear cut plane sat at the lowest point of the rear glass; a hatch's boot runs on behind it. Then two "fixes" moved numbers by one or two rays elsewhere (a global liner budget, a debris pass that also took backing an occupant never sees, which re-opened seams for the outside view). | Cut planes follow the body, not a guess from the glass. A cleanup pass removes only what the audit's own rule calls debris AND an occupant sees. Narrow every geometry edit to the faces it is about (the wheel-house split touches only faces reaching into a house), or unrelated numbers drift. |
| 33 | Role patterns matched inside words: `int_` in "Carpaint_" made a whole body interior, `wheel` took steering wheels and wheel wells as rims, `diff` dropped a rear diffuser. | Default role patterns anchor on word edges. After changing one, diff the ROLE TABLE of all three reference cars (`convert_car.py <key> roles`). |
| 34 | The Felicia's short windshield put the first seat guess so far back that the B-pillar search window ended halfway through the pillar; the cabin was then built 2 studs too far back and "cabin clear" deleted the tailgate (leaks 15.8). | When no pillar is found, search again forward to the windshield top (`measure_b_pillar` fallback). Cars that measure a pillar on the first try are untouched by construction. |
| 35 | Bodies modelled as one mesh keep their badges: role patterns only see object and material names. | `debadge()`: detailed chrome/trim islands (30+ faces, under 25 cm) stuck on the paint that are paper thin (lettering, model plates) or small and on the centre line (logos) become paint; trim only from 100 faces and 3 cm up. Looser rules caught the E-Class belt chrome (2-face segments), the Civic's mirror glass and the X7's 1 cm door inserts, which plug holes in the panel (X7 leaks 0.38 -> 1.13). Print what a new rule catches on every reference car before trusting it. |
| 36 | A part added before the cabin liner is a wall to the liner and changes how it closes seams everywhere: a rear bulkhead fixed the Logan's boot slot but opened the starter's door seams (0.89 -> 1.26). The audit also counted two-sided panels as holes whenever the ray hit the back copy first. | Parts that only block sight lines go in last, after the liner and every visibility pass (even after the liner, the bulkhead shifted what the culls cut: E-Class outside QA 1052 -> 1063). The audit treats a back-face hit as drawn when an opposite-facing face shares the spot. |

## Checklist for a new car

1. Add the model to `cars.json`. NonCommercial licences are not allowed (the game earns Robux). Debadge.
2. Run `convert_car.py <key>`. Read the log, not only the result. Check:
   - the measured B pillar position;
   - "cabin sealed with seams up to X studs" (above 0.3 means the body has a big hole, so check why);
   - the `INTERIOR_AUDIT` line and its worst spots;
   - every `WARNING`.
3. Render the outside QA sheet (`qa_car.py`). Any magenta is a hole.
4. Render the 12-view review sheet. Look at every view, especially the rear seats and the sideways glances.
5. If something looks wrong, render with `CC_PREVIEW_DEBUG=1` and probe the pixel to find which generator made it.
   Fix the generator, then re-run both reference cars.

## The same rules for buildings and props

- One-sided faces apply everywhere. An interior visible through a shop window needs its own walls facing inward, and a facade seen from behind is invisible.
- Generate from the volume (what is solid, what is open air), never from one camera position.
- Audit by rays from many street-level eye points: no sky through walls, no loose shards, no z-fighting. Do it before rendering pretty pictures.
- Measure openings, floors and roofs with rays against the real surfaces, and print every measurement.
- Put audit eye points where a real avatar's head can be (under ceilings, out of walls), or the audit chases ghosts.
- Any surface built at an offset from a wall needs its edges closed back to the wall.
- Where a window, door or panel stops short of the frame, close the slot itself with a one-sided surface facing out.
- A decision about what a surface is (pillar, wall, opening) must hold over a minimum width, or thin strips of the source turn into shards.
- Tag generated faces by origin so any bad pixel can be traced back to its source.

## Tools (in `blender/scripts`)

| Tool | What it does |
|---|---|
| `cabin_liner.py` | Builds the cabin liner. It voxelises the walls, seals the seams, flood-fills the air from the seats, runs marching cubes, then makes the exact cut along the glass and trim edges. |
| `interior_audit.py <blend>` | Measures leaks and crumbs from every seat. It runs automatically at the end of `convert_car.py`. |
| `preview_car.py` | Renders the review views. Adds the `look` free camera (`CC_PREVIEW_LOOK`), `CC_PREVIEW_DEBUG` origin colours and `CC_PREVIEW_SAMPLES`. |
| `qa_car.py` | Builds the outside QA sheet, where holes show as magenta. |
| `requirements.txt` | Lists the Python packages for the pipeline: bpy, numpy, scipy and scikit-image. |
