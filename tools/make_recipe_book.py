#!/usr/bin/env python3
"""Builds Larder/Resources/recipe-book.json, the bundled starter recipe book (LARD-94).
Written once by Claude for Larder (no recipe sites). Amounts are for 2; kcal and macros a serving
are estimates. Each recipe: header line "title | meals | minutes | kcal | protein | carbs | fat | pitch",
then "- " ingredient lines "name; qty; unit" (add "; staple" for salt, oil and the like), then
"> " method steps."""
import json, pathlib, uuid

R = """
Overnight oats with berries | breakfast | 5 | 380 | 16 | 55 | 10 | Soaked oats with yoghurt and berries, ready when you wake
- Rolled oats; 100; g
- Greek yoghurt; 150; g
- Milk; 200; ml
- Frozen berries; 150; g
- Honey; 2; tsp
> Stir the oats, yoghurt and milk together in two jars or bowls.
> Top with the berries and honey, cover and chill overnight.
> Stir and eat cold, with a splash more milk if it's thick.

Scrambled eggs on toast | breakfast | 10 | 390 | 22 | 30 | 20 | Soft eggs on wholemeal toast with chives
- Eggs; 4; count
- Wholemeal bread; 4; slices
- Butter; 10; g
- Milk; 2; tbsp
- Chives; 1; tbsp
- Salt and pepper; ; ; staple
> Toast the bread.
> Beat the eggs with the milk, salt and pepper.
> Melt the butter in a pan over a low heat, add the eggs and stir gently until just set.
> Pile onto the toast and scatter over the chives.

Porridge with banana and cinnamon | breakfast | 10 | 360 | 12 | 60 | 8 | Creamy oats with sliced banana and a pinch of cinnamon
- Porridge oats; 100; g
- Milk; 500; ml
- Bananas; 2; count
- Ground cinnamon; 1; tsp
> Put the oats and milk in a pan and bring to a simmer, stirring.
> Cook for 4 to 5 minutes until thick and creamy.
> Spoon into bowls and top with sliced banana and cinnamon.

Veggie breakfast omelette | breakfast,lunch | 15 | 320 | 22 | 6 | 22 | Three-egg omelette with peppers, spinach and cheese
- Eggs; 6; count
- Red pepper; 1; count
- Spinach; 60; g
- Cheddar; 30; g
- Olive oil; 1; tsp; staple
- Salt and pepper; ; ; staple
> Slice the pepper and soften it in the oil for 3 minutes, then wilt in the spinach and set aside.
> Beat three eggs with salt and pepper, pour into the pan and cook until almost set.
> Spoon over half the veg and cheese, fold and slide onto a plate. Repeat for the second.

Greek yoghurt pot with granola | breakfast | 5 | 330 | 20 | 38 | 10 | Thick yoghurt, crunchy granola and fruit
- Greek yoghurt; 300; g
- Granola; 60; g
- Apple; 1; count
- Honey; 2; tsp
> Spoon the yoghurt into two bowls.
> Top with diced apple, the granola and a drizzle of honey.

Smashed avocado and egg toast | breakfast | 10 | 420 | 18 | 32 | 24 | Avocado on toast with a poached egg and chilli
- Avocado; 1; count
- Eggs; 2; count
- Sourdough bread; 2; slices
- Lemon; 0.5; count
- Chilli flakes; 1; pinch; staple
- Salt and pepper; ; ; staple
> Toast the bread. Poach the eggs in barely simmering water for 3 minutes.
> Mash the avocado with lemon juice, salt and pepper and spread on the toast.
> Top each with an egg and a pinch of chilli flakes.

Banana and oat pancakes | breakfast | 15 | 350 | 15 | 50 | 10 | Three-ingredient pancakes with berries
- Bananas; 2; count
- Eggs; 2; count
- Porridge oats; 80; g
- Frozen berries; 100; g
- Olive oil; 1; tsp; staple
> Blend the bananas, eggs and oats into a batter.
> Cook small spoonfuls in a lightly oiled pan for 2 minutes a side.
> Warm the berries in a pan and spoon over the pancakes.

Breakfast burrito | breakfast,lunch | 15 | 460 | 26 | 42 | 20 | Eggs, beans and salsa in a warm wrap
- Tortilla wraps; 2; count
- Eggs; 4; count
- Black beans; 200; g
- Tomatoes; 2; count
- Cheddar; 30; g
- Salt and pepper; ; ; staple
> Drain and warm the beans. Chop the tomatoes.
> Scramble the eggs with salt and pepper.
> Fill the warm wraps with eggs, beans, tomato and cheese, then roll up.

Chicken, avocado and bean salad | lunch | 15 | 450 | 38 | 25 | 22 | Crunchy salad with chicken, beans and lime
- Cooked chicken breast; 200; g
- Avocado; 1; count
- Mixed beans; 200; g
- Cherry tomatoes; 150; g
- Little gem lettuce; 2; count
- Lime; 1; count
- Olive oil; 1; tbsp; staple
> Drain the beans. Halve the tomatoes and slice the chicken and avocado.
> Toss everything with the lettuce, lime juice, oil, salt and pepper.

Tuna and sweetcorn jacket potato | lunch | 15 | 480 | 30 | 65 | 10 | Microwave jacket with tuna, sweetcorn and yoghurt
- Baking potatoes; 2; count
- Tinned tuna; 2; count
- Sweetcorn; 150; g
- Greek yoghurt; 4; tbsp
- Spring onions; 2; count
> Prick the potatoes and microwave for 8 to 10 minutes until soft.
> Mix the drained tuna with sweetcorn, yoghurt and sliced spring onion.
> Split the potatoes and pile the filling on top.

Lentil and tomato soup | lunch | 30 | 340 | 18 | 50 | 6 | Thick red lentil soup with cumin
- Red lentils; 120; g
- Chopped tomatoes; 400; g
- Onion; 1; count
- Carrot; 1; count
- Vegetable stock cube; 1; count
- Ground cumin; 1; tsp
- Olive oil; 1; tbsp; staple
> Soften the chopped onion and carrot in the oil for 5 minutes, then stir in the cumin.
> Add the lentils, tomatoes, crumbled stock cube and 600 ml water.
> Simmer for 20 minutes until the lentils are soft, then blend if you like.

Halloumi and roasted veg wrap | lunch | 20 | 520 | 24 | 45 | 26 | Grilled halloumi with peppers and hummus
- Halloumi; 150; g
- Tortilla wraps; 2; count
- Red pepper; 1; count
- Courgette; 1; count
- Hummus; 4; tbsp
- Olive oil; 1; tsp; staple
> Slice the pepper and courgette and fry in the oil until charred.
> Slice and fry the halloumi for 2 minutes a side.
> Spread the wraps with hummus, fill with veg and halloumi, and roll.

Prawn and noodle salad | lunch | 15 | 420 | 28 | 50 | 10 | Cold noodles with prawns, crunchy veg and lime
- Cooked prawns; 200; g
- Rice noodles; 120; g
- Carrot; 1; count
- Cucumber; 0.5; count
- Lime; 1; count
- Soy sauce; 2; tbsp
- Sweet chilli sauce; 1; tbsp
> Soak the noodles in boiling water for 5 minutes, then rinse in cold water.
> Cut the carrot and cucumber into thin strips.
> Toss everything with the lime juice, soy and sweet chilli.

Chicken Caesar-style salad | lunch | 15 | 430 | 40 | 15 | 22 | Crisp lettuce, chicken and a light yoghurt dressing
- Cooked chicken breast; 250; g
- Romaine lettuce; 1; count
- Parmesan; 20; g
- Greek yoghurt; 4; tbsp
- Lemon; 0.5; count
- Wholemeal bread; 1; slices
- Garlic; 1; cloves; staple
> Toast the bread and cut into cubes.
> Mix the yoghurt, lemon juice, grated garlic and half the parmesan.
> Toss the lettuce, sliced chicken and dressing, then top with croutons and the rest of the parmesan.

Egg fried rice | lunch,dinner | 15 | 450 | 18 | 60 | 14 | Quick fried rice with peas and spring onion
- Cooked rice; 400; g
- Eggs; 3; count
- Frozen peas; 150; g
- Spring onions; 4; count
- Soy sauce; 2; tbsp
- Vegetable oil; 1; tbsp; staple
> Heat the oil in a wok, add the peas and sliced spring onions and fry for 2 minutes.
> Add the rice and fry until hot through.
> Push to one side, scramble the eggs in the space, then stir it all together with the soy.

Mediterranean couscous salad | lunch | 15 | 410 | 14 | 55 | 14 | Couscous with feta, cucumber, tomato and mint
- Couscous; 120; g
- Feta; 80; g
- Cucumber; 0.5; count
- Cherry tomatoes; 150; g
- Mint; 1; handful
- Lemon; 1; count
- Olive oil; 1; tbsp; staple
> Pour 150 ml boiling water over the couscous, cover for 5 minutes, then fluff with a fork.
> Chop the cucumber, tomatoes and mint and crumble the feta.
> Mix everything with the lemon juice and oil.

Smoked salmon bagel | lunch,breakfast | 5 | 410 | 24 | 45 | 14 | Bagel with soft cheese, smoked salmon and cucumber
- Bagels; 2; count
- Smoked salmon; 100; g
- Light soft cheese; 50; g
- Cucumber; 0.25; count
- Lemon; 0.5; count
> Toast the bagels.
> Spread with soft cheese and top with salmon, cucumber and a squeeze of lemon.

Chicken and veg stir-fry | dinner | 20 | 480 | 40 | 50 | 12 | Quick chicken stir-fry with noodles and crunchy veg
- Chicken breast; 300; g
- Egg noodles; 150; g
- Stir-fry veg; 300; g
- Soy sauce; 3; tbsp
- Garlic; 2; cloves; staple
- Fresh ginger; 1; thumb
- Vegetable oil; 1; tbsp; staple
> Cook the noodles. Slice the chicken thinly.
> Stir-fry the chicken in the oil for 5 minutes, then add garlic, ginger and the veg for 3 minutes.
> Toss in the noodles and soy and cook for a minute more.

Turkey chilli | dinner | 40 | 470 | 40 | 45 | 12 | Lean mince chilli with kidney beans and rice
- Turkey mince; 400; g
- Kidney beans; 400; g
- Chopped tomatoes; 400; g
- Onion; 1; count
- Red pepper; 1; count
- Rice; 120; g
- Chilli powder; 2; tsp
- Olive oil; 1; tbsp; staple
> Soften the chopped onion and pepper in the oil, then brown the mince.
> Stir in the chilli powder, tomatoes and drained beans and simmer for 25 minutes.
> Cook the rice and serve the chilli on top.

Salmon with roasted veg | dinner | 30 | 520 | 34 | 30 | 28 | Oven-baked salmon on peppers, courgette and new potatoes
- Salmon fillets; 2; count
- New potatoes; 300; g
- Courgette; 1; count
- Red pepper; 1; count
- Lemon; 1; count
- Olive oil; 1; tbsp; staple
> Heat the oven to 200°C (180°C fan). Halve the potatoes and roast with the oil for 15 minutes.
> Add the chopped courgette and pepper and put the salmon on top with lemon slices.
> Roast for 12 to 15 minutes until the salmon flakes.

Chickpea and spinach curry | dinner | 30 | 450 | 16 | 60 | 14 | Mild coconut curry with chickpeas and spinach
- Chickpeas; 400; g
- Spinach; 150; g
- Light coconut milk; 400; ml
- Onion; 1; count
- Curry paste; 2; tbsp
- Rice; 120; g
- Vegetable oil; 1; tbsp; staple
> Soften the chopped onion in the oil, then stir in the curry paste for a minute.
> Add the drained chickpeas and coconut milk and simmer for 15 minutes.
> Stir in the spinach until it wilts, and serve with rice.

Spaghetti bolognese | dinner | 40 | 560 | 35 | 65 | 16 | Classic beef ragù with carrot, celery and spaghetti
- Lean beef mince; 400; g
- Spaghetti; 160; g
- Chopped tomatoes; 400; g
- Onion; 1; count
- Carrot; 1; count
- Celery; 1; sticks
- Garlic; 2; cloves; staple
- Olive oil; 1; tbsp; staple
> Soften the finely chopped onion, carrot, celery and garlic in the oil for 8 minutes.
> Brown the mince, then add the tomatoes and simmer for 20 minutes.
> Cook the spaghetti and serve the sauce on top.

Chicken fajitas | dinner | 25 | 520 | 40 | 50 | 16 | Spiced chicken and peppers in warm wraps
- Chicken breast; 300; g
- Peppers; 2; count
- Red onion; 1; count
- Tortilla wraps; 4; count
- Fajita seasoning; 2; tbsp
- Greek yoghurt; 4; tbsp
- Vegetable oil; 1; tbsp; staple
> Slice the chicken, peppers and onion and toss with the seasoning.
> Fry in the oil over a high heat for 8 to 10 minutes until the chicken is cooked.
> Warm the wraps and fill with the chicken, peppers and a spoon of yoghurt.

Cod with crushed peas and potatoes | dinner | 30 | 430 | 36 | 45 | 10 | Pan-fried cod with minty peas and new potatoes
- Cod fillets; 2; count
- New potatoes; 300; g
- Frozen peas; 250; g
- Mint; 1; handful
- Lemon; 1; count
- Butter; 10; g
- Olive oil; 1; tbsp; staple
> Boil the potatoes for 15 minutes, adding the peas for the last 3.
> Fry the cod in the oil for 3 to 4 minutes a side.
> Drain and lightly crush the peas with the butter, mint and lemon, and serve with the cod and potatoes.

Beef and broccoli | dinner | 25 | 500 | 36 | 50 | 16 | Takeaway-style beef with broccoli and rice
- Beef steak strips; 300; g
- Broccoli; 1; count
- Rice; 120; g
- Soy sauce; 3; tbsp
- Honey; 1; tbsp
- Garlic; 2; cloves; staple
- Cornflour; 1; tsp; staple
- Vegetable oil; 1; tbsp; staple
> Cook the rice. Mix the soy, honey, garlic, cornflour and 4 tbsp water.
> Stir-fry the broccoli for 3 minutes, add the beef for 2 minutes.
> Pour in the sauce and bubble until glossy. Serve with the rice.

Vegetable lasagne | dinner | 60 | 520 | 22 | 60 | 20 | Layers of roasted veg, tomato and cheese sauce
- Lasagne sheets; 6; count
- Courgette; 1; count
- Aubergine; 1; count
- Passata; 500; g
- Milk; 400; ml
- Mozzarella; 125; g
- Plain flour; 2; tbsp; staple
- Butter; 20; g
> Heat the oven to 200°C (180°C fan). Dice the veg and simmer in the passata for 15 minutes.
> Melt the butter, stir in the flour, then whisk in the milk until thick.
> Layer veg, sheets and white sauce twice, top with mozzarella and bake for 35 minutes.

Sausage and bean casserole | dinner | 40 | 540 | 28 | 50 | 24 | Hearty sausages with beans, peppers and paprika
- Sausages; 6; count
- Cannellini beans; 400; g
- Chopped tomatoes; 400; g
- Onion; 1; count
- Red pepper; 1; count
- Smoked paprika; 1; tsp
- Olive oil; 1; tbsp; staple
> Brown the sausages in the oil, then add the chopped onion and pepper for 5 minutes.
> Stir in the paprika, tomatoes and drained beans.
> Simmer for 25 minutes and serve with crusty bread or greens.

Teriyaki salmon with rice | dinner | 25 | 540 | 34 | 60 | 16 | Sticky glazed salmon with rice and pak choi
- Salmon fillets; 2; count
- Rice; 120; g
- Pak choi; 2; count
- Soy sauce; 3; tbsp
- Honey; 1; tbsp
- Fresh ginger; 1; thumb
> Cook the rice. Mix the soy, honey and grated ginger.
> Fry the salmon skin-side down for 4 minutes, turn, pour over the sauce and cook for 3 minutes.
> Wilt the pak choi in the pan and serve with the rice.

Chicken tikka traybake | dinner | 40 | 490 | 40 | 40 | 16 | Spiced chicken and potatoes roasted in one tray
- Chicken thighs; 4; count
- Potatoes; 400; g
- Red onion; 1; count
- Tikka paste; 2; tbsp
- Greek yoghurt; 4; tbsp
- Olive oil; 1; tbsp; staple
> Heat the oven to 200°C (180°C fan). Coat the chicken in the paste and half the yoghurt.
> Toss the chopped potatoes and onion wedges in the oil in a tray and add the chicken.
> Roast for 35 minutes, then serve with the rest of the yoghurt.

Pork stir-fry with cashews | dinner | 20 | 520 | 34 | 45 | 20 | Pork strips with peppers, cashews and noodles
- Pork loin steaks; 300; g
- Egg noodles; 150; g
- Peppers; 2; count
- Cashews; 30; g
- Soy sauce; 3; tbsp
- Vegetable oil; 1; tbsp; staple
> Cook the noodles. Slice the pork and peppers.
> Stir-fry the pork for 4 minutes, add the peppers for 3.
> Toss with the noodles, soy and cashews.

Mushroom risotto | dinner | 35 | 500 | 14 | 75 | 14 | Creamy risotto with mushrooms and parmesan
- Risotto rice; 150; g
- Mushrooms; 250; g
- Onion; 1; count
- Vegetable stock cube; 1; count
- Parmesan; 30; g
- Butter; 15; g
- Olive oil; 1; tbsp; staple
> Make 800 ml stock. Soften the chopped onion in the oil, add the sliced mushrooms for 5 minutes.
> Stir in the rice, then add the stock a ladle at a time, stirring, for 20 minutes.
> Stir in the butter and parmesan.

Fish tacos | dinner | 25 | 480 | 30 | 50 | 16 | Spiced white fish with slaw in soft tacos
- White fish fillets; 300; g
- Small tortillas; 6; count
- Red cabbage; 0.25; count
- Lime; 1; count
- Greek yoghurt; 4; tbsp
- Smoked paprika; 1; tsp
- Olive oil; 1; tbsp; staple
> Rub the fish with paprika and oil and fry for 3 minutes a side, then flake.
> Shred the cabbage and toss with lime juice and a pinch of salt.
> Fill warm tortillas with fish, slaw and yoghurt.

Lamb kofta with flatbreads | dinner | 30 | 560 | 32 | 45 | 26 | Spiced lamb skewers with salad and tzatziki
- Lamb mince; 300; g
- Flatbreads; 2; count
- Ground cumin; 1; tsp
- Cucumber; 0.5; count
- Greek yoghurt; 150; g
- Tomatoes; 2; count
- Mint; 1; handful
> Mix the mince with cumin, salt and pepper and shape into 6 sausages.
> Grill or fry for 10 to 12 minutes, turning.
> Grate the cucumber into the yoghurt with chopped mint, and serve with flatbreads and tomato.

Prawn linguine | dinner | 20 | 520 | 30 | 65 | 14 | Garlic and chilli prawns with lemony pasta
- Linguine; 160; g
- Raw prawns; 200; g
- Cherry tomatoes; 200; g
- Lemon; 1; count
- Garlic; 2; cloves; staple
- Chilli flakes; 1; pinch; staple
- Olive oil; 1; tbsp; staple
> Cook the pasta.
> Fry the garlic and chilli in the oil, add the halved tomatoes for 3 minutes, then the prawns until pink.
> Toss with the pasta, lemon juice and a splash of pasta water.

Stuffed sweet potatoes | dinner,lunch | 30 | 450 | 16 | 70 | 12 | Sweet potatoes filled with spiced black beans and feta
- Sweet potatoes; 2; count
- Black beans; 400; g
- Red onion; 1; count
- Feta; 60; g
- Ground cumin; 1; tsp
- Olive oil; 1; tbsp; staple
> Prick the sweet potatoes and microwave for 10 minutes until soft.
> Fry the chopped onion in the oil, add the cumin and drained beans for 5 minutes.
> Split the potatoes, fill with beans and crumble over the feta.

Chicken and leek pie with mash top | dinner | 50 | 540 | 40 | 45 | 20 | Creamy chicken and leek under a mustardy mash
- Chicken thighs; 400; g
- Leeks; 2; count
- Potatoes; 600; g
- Chicken stock cube; 1; count
- Light crème fraîche; 100; g
- Wholegrain mustard; 1; tsp
- Olive oil; 1; tbsp; staple
> Boil the potatoes and mash with the mustard. Heat the oven to 200°C (180°C fan).
> Brown the diced chicken in the oil, add the sliced leeks for 5 minutes, then 200 ml stock and the crème fraîche.
> Tip into a dish, top with the mash and bake for 25 minutes until golden.

Bean and veg chilli | dinner | 35 | 430 | 18 | 65 | 8 | Smoky three-bean chilli with sweet potato
- Mixed beans; 400; g
- Kidney beans; 400; g
- Sweet potatoes; 1; count
- Chopped tomatoes; 400; g
- Onion; 1; count
- Smoked paprika; 2; tsp
- Olive oil; 1; tbsp; staple
> Soften the chopped onion in the oil and stir in the paprika.
> Add the diced sweet potato, tomatoes, drained beans and 200 ml water.
> Simmer for 25 minutes until the potato is soft.
"""

MEALS = {"breakfast", "lunch", "dinner"}
NS = uuid.UUID("6a1d4c3e-9b0f-4e21-8d1a-1a2b3c4d5e6f")
recipes = []
for block in [b for b in R.strip().split("\n\n") if b.strip()]:
    lines = block.strip().splitlines()
    title, meals, minutes, kcal, p, c, f, pitch = [x.strip() for x in lines[0].split("|")]
    assert set(meals.split(",")) <= MEALS, title
    ingredients, method = [], []
    for line in lines[1:]:
        if line.startswith("- "):
            parts = [x.strip() for x in line[2:].split(";")]
            name, qty, unit = parts[0], parts[1], parts[2] if len(parts) > 2 else ""
            ingredients.append({"id": str(uuid.uuid5(NS, title + "/" + name)), "name": name,
                                "quantity": float(qty) if qty else None, "unit": unit or "count",
                                "isStaple": len(parts) > 3 and parts[3] == "staple"})
        elif line.startswith("> "):
            method.append(line[2:].strip())
        else:
            raise ValueError(line)
    assert ingredients and method, title
    recipes.append({"id": str(uuid.uuid5(NS, title)), "title": title, "minutes": int(minutes),
                    "kcalPerServing": int(kcal), "servings": 2, "ingredients": ingredients, "method": method,
                    "pitch": pitch, "mealTypes": meals.split(","), "proteinG": float(p), "carbsG": float(c),
                    "fatG": float(f)})
assert len({r["title"] for r in recipes}) == len(recipes)
out = pathlib.Path(__file__).resolve().parent.parent / "Larder/Resources/recipe-book.json"
out.write_text(json.dumps(recipes, indent=1, ensure_ascii=False) + "\n")
print(len(recipes), "recipes ->", out)
