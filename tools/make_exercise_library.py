#!/usr/bin/env python3
"""Builds Larder/Resources/exercise-library.json from the table below (LARD-94).
Written once by Claude for Larder; edit the table and re-run. Fields:
name | types | kit | muscles | level | sets | reps | seconds | each side | move | how to"""
import json, pathlib

T = """
Bodyweight squat|strength,hiit|none|legs,glutes|1|3|12||n|squat|Feet shoulder-width apart, sit back and down as if onto a chair, chest up, then stand. Easier: squat to a chair.
Goblet squat|strength|dumbbells,kettlebell|legs,glutes,core|2|3|10||n|squat|Hold one weight at your chest and sit back and down, elbows inside the knees. Easier: lighter weight, squat to a chair.
Dumbbell front squat|strength|dumbbells|legs,glutes,core|2|3|10||n|squat|Rest a dumbbell on each shoulder, elbows forward, and squat keeping your chest tall.
Split squat|strength|none,dumbbells|legs,glutes|2|3|8||y|lunge|Stand in a long stride and lower the back knee towards the floor, then push up through the front foot. Easier: hold a wall.
Reverse lunge|strength|none,dumbbells|legs,glutes|1|3|8||y|lunge|Step one foot back and lower until both knees bend, then push through the front heel to stand. Easier: shorter step.
Walking lunge|strength|none,dumbbells|legs,glutes|2|3|10||y|lunge|Step forward into a lunge, then bring the back foot through into the next one. Easier: static lunges.
Lateral lunge|strength|none,dumbbells|legs,glutes|2|3|8||y|lunge|Step wide to one side and sit back into that hip, other leg straight, then push back. Easier: smaller step.
Step-up|strength|bench,none|legs,glutes|1|3|10||y|lunge|Step onto a sturdy step or bench with the whole foot, stand tall, then step down slowly. Easier: lower step.
Bulgarian split squat|strength|bench,dumbbells|legs,glutes|3|3|8||y|lunge|Back foot on a bench, lower the back knee straight down, then drive up through the front heel. Easier: no weights.
Wall sit|strength|none|legs|1|3||30|n|squat|Back against a wall, slide down until knees are bent, and hold. Easier: higher up the wall.
Glute bridge|strength|none|glutes,core|1|3|12||n|glute|Lie on your back, knees bent, squeeze your glutes to lift your hips, pause, then lower.
Single-leg glute bridge|strength|none|glutes,core|2|3|8||y|glute|As a glute bridge, with one foot lifted. Keep the hips level. Easier: two feet.
Hip thrust|strength|bench,dumbbells|glutes,legs|2|3|10||n|glute|Shoulders on a bench, weight across your hips, drive your hips up until level, then lower.
Romanian deadlift|strength|dumbbells,kettlebell|glutes,legs,back|2|3|10||n|deadlift|Weights in front of your thighs, push your hips back with a soft knee bend, then stand tall. Keep your back flat.
Single-leg Romanian deadlift|strength|dumbbells,none|glutes,legs,core|3|3|8||y|deadlift|Hinge forward on one leg, other leg reaching back, then stand. Easier: back toes on the floor.
Kettlebell deadlift|strength|kettlebell|glutes,legs,back|1|3|10||n|deadlift|Bell between your feet, hinge down to grip it, then stand tall by driving your hips forward.
Kettlebell swing|strength,hiit|kettlebell|glutes,legs,core,heart|2|3|12||n|deadlift|Hinge and let the bell swing back, then snap your hips forward so it floats to chest height. Use a lighter bell to start.
Calf raise|strength|none,dumbbells|legs|1|3|15||n|squat|Rise onto your toes slowly, pause, then lower. Hold a wall for balance.
Push-up|strength|none|chest,arms,core|2|3|8||n|pushUp|Hands under shoulders, body straight, lower your chest towards the floor, then push away. Easier: knees down.
Incline push-up|strength|bench,none|chest,arms|1|3|10||n|pushUp|Hands on a bench, worktop or wall, body straight, lower your chest to it and push away.
Dumbbell floor press|strength|dumbbells|chest,arms|1|3|10||n|press|Lie on the floor, press the dumbbells up over your chest, lower until your elbows touch the floor.
Dumbbell bench press|strength|dumbbells,bench|chest,arms|2|3|10||n|press|Lie on a bench and press the dumbbells up over your chest, then lower slowly to chest level.
Chest press machine|strength|gym|chest,arms|1|3|12||n|press|Set the seat so the handles are at chest height, press forward, then return slowly.
Dumbbell row|strength|dumbbells,bench|back,arms|1|3|10||y|row|One hand on a bench, back flat, pull the dumbbell to your hip, then lower slowly.
Bent-over row|strength|dumbbells,kettlebell|back,arms|2|3|10||n|row|Hinge forward with a flat back and pull both weights to your ribs, squeezing your shoulder blades.
Band row|strength|band|back,arms|1|3|12||n|row|Anchor a band at chest height and pull the handles to your ribs, elbows close to your sides.
Seated cable row|strength|gym|back,arms|1|3|12||n|row|Sit tall, pull the handle to your stomach, squeeze your shoulder blades, then let it out slowly.
Lat pulldown|strength|gym|back,arms|1|3|12||n|row|Pull the bar down to your upper chest, elbows down and back, then let it rise slowly.
Assisted pull-up|strength|gym|back,arms|2|3|6||n|row|Use the assisted machine or a band, pull your chin over the bar, then lower slowly.
Superman|strength|none|back,glutes|1|3|10||n|glute|Lie face down and lift your arms, chest and legs a little, pause, then lower.
Overhead press|strength|dumbbells,kettlebell|shoulders,arms|2|3|10||n|press|Weights at shoulder height, press them overhead without arching your back, then lower. Easier: seated.
Arnold press|strength|dumbbells|shoulders,arms|2|3|10||n|press|Start with palms facing you at shoulder height, turn them out as you press overhead.
Lateral raise|strength|dumbbells,band|shoulders|1|3|12||n|press|Lift light weights out to the sides to shoulder height, elbows soft, then lower slowly.
Shoulder press machine|strength|gym|shoulders,arms|1|3|12||n|press|Press the handles overhead, then lower until your hands are level with your shoulders.
Bicep curl|strength|dumbbells,band|arms|1|3|12||n|row|Elbows by your sides, curl the weights up, then lower slowly.
Hammer curl|strength|dumbbells|arms|1|3|12||n|row|Palms facing each other, curl the weights up, then lower slowly.
Tricep dip|strength|bench,none|arms,chest|2|3|10||n|pushUp|Hands on a bench or chair behind you, bend your elbows to lower, then press up. Easier: feet closer.
Overhead tricep extension|strength|dumbbells|arms|1|3|12||n|press|Hold one dumbbell overhead with both hands, lower it behind your head, then straighten your arms.
Tricep pushdown|strength|gym,band|arms|1|3|12||n|press|Elbows at your sides, push the bar or band down until your arms are straight.
Leg press|strength|gym|legs,glutes|1|3|12||n|squat|Feet hip-width on the plate, lower until your knees are at about a right angle, then press away.
Leg curl machine|strength|gym|legs|1|3|12||n|glute|Curl your heels towards you under control, then let the pad return slowly.
Leg extension machine|strength|gym|legs|1|3|12||n|squat|Straighten your legs to lift the pad, pause, then lower slowly.
Cable woodchop|strength|gym,band|core,shoulders|2|3|10||y|other|Pull the handle diagonally across your body from high to low, turning through your chest, hips steady.
Farmer's carry|strength|dumbbells,kettlebell|core,arms,full|1|3||40|n|walk|Hold a heavy weight in each hand and walk tall with your shoulders back.
Suitcase carry|strength|dumbbells,kettlebell|core|2|3||30|y|walk|Carry one weight on one side and walk tall without leaning.
Thruster|strength,hiit|dumbbells|full,legs,shoulders,heart|2|3|10||n|squat|Squat with weights at your shoulders, then stand and press them overhead in one move.
Dumbbell clean and press|strength,hiit|dumbbells|full,heart|3|3|8||n|press|Pull the weights from your knees to your shoulders, then press them overhead. Keep it smooth.
Kettlebell goblet clean|strength|kettlebell|full,arms|2|3|8||n|deadlift|Swing the bell between your legs and pull it to your chest, then squat or lower it again.
Turkish get-up|strength|kettlebell,dumbbells|full,core,shoulders|3|2|3||y|other|Lie down holding a weight up, and stand up step by step with it overhead. Learn it with no weight first.
Plank|strength|none|core|1|3||30|n|plank|Forearms under shoulders, body straight from head to heels, breathe steadily. Easier: knees down.
Side plank|strength|none|core|2|3||20|y|plank|On one forearm, stack your feet and lift your hips into a straight line. Easier: knees bent.
Dead bug|strength|none|core|1|3|8||y|other|On your back, arms up and knees bent, slowly lower the opposite arm and leg, keeping your lower back down.
Bird dog|strength|none|core,back|1|3|8||y|other|On hands and knees, reach one arm and the opposite leg out long, pause, then return.
Bear hold|strength|none|core,shoulders|2|3||20|n|plank|On hands and knees, lift your knees an inch off the floor and hold, back flat.
Hollow hold|strength|none|core|3|3||20|n|plank|On your back, lift your shoulders and legs a little, lower back pressed down. Easier: knees bent.
Russian twist|strength|none,dumbbells|core|2|3|16||n|other|Sit leaning back a little, feet down, and turn your chest side to side. Easier: no weight.
Pallof press|strength|band,gym|core|1|3|10||y|press|Stand side-on to a band or cable, press it straight out from your chest and resist the pull.
Mountain climbers|hiit|none|core,heart|2|3||30|n|intervals|In a high plank, drive your knees to your chest one at a time. Easier: step them in slowly.
Jumping jacks|hiit|none|heart,full|1|3||30|n|intervals|Jump your feet out and arms up, then back. Easier: step out one foot at a time.
High knees|hiit|none|heart,legs|2|3||30|n|intervals|Run on the spot lifting your knees. Easier: march with high knees.
Burpee|hiit|none|full,heart|3|3|8||n|intervals|Squat, put your hands down, step or jump back to a plank, then return and stand. Easier: step, no jump.
Squat jump|hiit|none|legs,heart|3|3|10||n|squat|Squat, then jump up softly and land with bent knees. Easier: bodyweight squat on your toes.
Skater hops|hiit|none|legs,heart|2|3||30|n|lunge|Hop side to side, landing on one foot. Easier: step side to side.
Fast feet|hiit|none|heart,legs|1|3||20|n|intervals|Quick small steps on the spot on the balls of your feet.
Plank shoulder taps|hiit,strength|none|core,shoulders|2|3|16||n|plank|In a high plank, tap each shoulder in turn, keeping your hips still. Easier: knees down.
Kettlebell swing intervals|hiit|kettlebell|glutes,heart|2|6||20|n|deadlift|Swing for 20 seconds, rest 40. Hinge at the hips, don't squat.
Rowing machine intervals|hiit|cardio-machine|full,heart|2|6||60|n|row|Row hard for a minute, then easy for a minute. Push with your legs first, then pull.
Bike sprints|hiit|cardio-machine|legs,heart|2|6||30|n|cycle|Pedal fast with resistance for 30 seconds, then easy for 90.
Battle ropes|hiit|gym|arms,shoulders,heart|2|5||20|n|intervals|Make waves with the ropes, knees soft, for 20 seconds, then rest.
Box step-overs|hiit|bench|legs,heart|2|3||40|n|lunge|Step up and over a low box or step and back again at a steady pace.
Brisk walk|walk,cardio|outdoors|heart,legs|1|1||2700|n|walk|A pace where you can talk but not sing. Start it on your Watch so it's recorded.
Hill walk|walk,cardio|outdoors|heart,legs,glutes|2|1||2700|n|walk|Walk a route with hills, pushing on the climbs and easing off downhill.
Incline treadmill walk|walk,cardio|cardio-machine|heart,legs,glutes|1|1||1800|n|walk|Set an incline of 5 to 10 and walk briskly without holding the rails.
Easy run|cardio|outdoors,cardio-machine|heart,legs|2|1||1800|n|walk|Run at a chatty pace. Walk breaks are fine: try 3 minutes running, 1 walking.
Run-walk intervals|cardio|outdoors,cardio-machine|heart,legs|1|1||1800|n|walk|Alternate 1 minute jogging with 2 minutes walking.
Cycle ride|cardio|outdoors|heart,legs|1|1||3600|n|cycle|Steady and easy: you should be able to hold a conversation the whole way.
Exercise bike|cardio|cardio-machine|heart,legs|1|1||1800|n|cycle|Steady pace with light resistance, enough to feel warm and breathe harder.
Spin class|cardio,hiit|gym|heart,legs|2|1||2700|n|cycle|Follow the instructor, but set the resistance to suit you. Go at your own pace.
Rowing machine|cardio|cardio-machine|full,heart|1|1||1200|n|row|Steady strokes: legs, then lean back, then arms, and back the other way.
Cross trainer|cardio|cardio-machine|full,heart|1|1||1800|n|walk|Steady pace, stand tall and use the handles to bring in your arms.
Stair climber|cardio|cardio-machine|legs,glutes,heart|2|1||900|n|lunge|Steady pace, stand tall, use the rails for balance only.
Swim|cardio|pool|full,heart|1|1||1800|n|other|Easy, steady lengths in any stroke. Rest at the wall when you need to.
Aqua aerobics|cardio|pool|full,heart|1|1||2700|n|other|Follow the class at your own pace; the water takes the strain off your joints.
Body pump class|strength|gym|full|2|1||2700|n|squat|Follow the instructor with light weights to start; form matters more than load.
Yoga class|strength|gym,none|core,full|1|1||2700|n|stretch|Follow the class and take the easier versions offered. Breathe steadily.
Pilates class|strength|gym,none|core|1|1||2700|n|plank|Follow the class, keeping movements slow and controlled.
Circuit class|hiit,strength|gym|full,heart|2|1||2700|n|intervals|Work at your own pace at each station; it's fine to rest.
Dance workout|cardio,hiit|none|heart,full|1|1||1800|n|intervals|Any dance class or video: keep moving and enjoy it.
Inchworm|strength|none|core,shoulders|2|3|6||n|plank|From standing, walk your hands out to a plank, then walk them back and stand.
Hip hinge drill|strength|none,band|glutes,back|1|2|10||n|deadlift|Hands on hips, push your hips back with a flat back, then stand. Learn the hinge before swings.
Cat-cow|strength|none|back,core|1|2|8||n|stretch|On hands and knees, round your back, then let it dip gently. Move slowly.
World's greatest stretch|strength|none|legs,back,full|1|2|5||y|lunge|From a lunge, put the same-side hand down and reach the other arm up, turning your chest.
Hamstring stretch|strength|none|legs|1|2||30|y|stretch|Heel on a low step, leg straight, hinge forward gently until you feel a stretch.
Hip flexor stretch|strength|none|legs,glutes|1|2||30|y|lunge|Kneel on one knee, squeeze that glute and shift forward gently.
Band pull-apart|strength|band|back,shoulders|1|3|15||n|row|Hold a band at shoulder height and pull it apart by squeezing your shoulder blades.
Face pull|strength|gym,band|back,shoulders|1|3|12||n|row|Pull a rope or band towards your face, elbows high, then return slowly.
Glute kickback|strength|none,band,gym|glutes|1|3|12||y|glute|On hands and knees or at a cable, push one heel back and up, squeezing your glute.
Clamshell|strength|none,band|glutes|1|3|15||y|glute|Lie on your side with knees bent and open your top knee, feet together.
Donkey kick|strength|none|glutes|1|3|12||y|glute|On hands and knees, push one bent leg up behind you, then lower.
Sumo squat|strength|none,dumbbells,kettlebell|legs,glutes|1|3|12||n|squat|Wide stance, toes out, sit straight down and stand. Hold a weight between your legs if you like.
Kettlebell halo|strength|kettlebell|shoulders,core|1|3|8||n|press|Circle the bell slowly around your head, keeping your stomach braced.
Renegade row|strength|dumbbells|back,core,arms|3|3|8||y|row|In a high plank on dumbbells, row one up, keeping hips still. Easier: knees down.
Bench step-up with knee drive|strength,hiit|bench|legs,glutes,heart|2|3|10||y|lunge|Step up and drive the other knee up, then step down slowly.
Reverse crunch|strength|none|core|2|3|10||n|other|On your back, knees bent, curl your hips off the floor towards your chest, then lower slowly.
Heel taps|strength|none|core|1|3|20||n|other|On your back, knees bent, reach side to side to touch your heels.
Flutter kicks|strength,hiit|none|core|2|3||20|n|other|On your back, legs low, make small kicks with your lower back pressed down. Easier: legs higher.
Shadow boxing|hiit,cardio|none|heart,arms,core|1|3||60|n|intervals|Light on your feet, throw straight punches and hooks, keep your guard up.
Skipping|hiit,cardio|none|heart,legs|2|5||30|n|intervals|Skip with a rope, or without one, staying light on the balls of your feet.
"""

KITS = {"none", "dumbbells", "kettlebell", "band", "bench", "gym", "cardio-machine", "pool", "outdoors"}
TYPES = {"strength", "hiit", "cardio", "walk"}
MOVES = {"squat", "row", "pushUp", "deadlift", "plank", "lunge", "press", "glute", "walk", "cycle", "intervals", "stretch", "other"}
items = []
for line in T.strip().splitlines():
    name, types, kit, muscles, level, sets, reps, seconds, side, move, how = line.split("|")
    t, k = types.split(","), kit.split(",")
    assert set(t) <= TYPES and set(k) <= KITS and move in MOVES, line
    assert bool(reps) != bool(seconds), line
    items.append({"name": name, "types": t, "kit": k, "muscles": muscles.split(","), "level": int(level),
                  "sets": int(sets), "reps": int(reps) if reps else None, "seconds": int(seconds) if seconds else None,
                  "eachSide": side == "y", "move": move, "howTo": how})
assert len({i["name"] for i in items}) == len(items)
out = pathlib.Path(__file__).resolve().parent.parent / "Larder/Resources/exercise-library.json"
out.parent.mkdir(exist_ok=True)
out.write_text(json.dumps(items, indent=1, ensure_ascii=False) + "\n")
print(len(items), "exercises ->", out)
