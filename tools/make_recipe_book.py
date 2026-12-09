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

Bacon and egg muffin | breakfast | 10 | 400 | 26 | 30 | 19 | Back bacon and a fried egg in a toasted muffin
- English muffins; 2; count
- Back bacon; 2; slices
- Eggs; 2; count
- Olive oil; 1; tsp; staple
> Grill the bacon and toast the muffins.
> Fry the eggs in the oil.
> Fill the muffins with bacon and egg.

Mushrooms on toast | breakfast | 10 | 300 | 11 | 32 | 14 | Garlicky mushrooms on sourdough
- Chestnut mushrooms; 250; g
- Garlic; 1; cloves
- Sourdough bread; 2; slices
- Butter; 15; g
- Parsley; 1; tbsp
> Slice the mushrooms and fry in the butter for 6 minutes with the crushed garlic.
> Toast the bread and pile the mushrooms on top with the parsley.

Shakshuka | breakfast,lunch | 25 | 330 | 18 | 20 | 19 | Eggs baked in a spiced tomato and pepper sauce
- Eggs; 4; count
- Tinned chopped tomatoes; 1; count
- Red pepper; 1; count
- Onion; 1; count
- Ground cumin; 1; tsp
- Smoked paprika; 1; tsp
- Olive oil; 1; tbsp; staple
> Soften the sliced onion and pepper in the oil for 8 minutes, then add the spices.
> Add the tomatoes and simmer for 8 minutes.
> Make four hollows, crack in the eggs, cover and cook for 6 minutes until the whites set.

Peanut butter banana toast | breakfast | 5 | 380 | 13 | 46 | 16 | Wholemeal toast with peanut butter and banana
- Wholemeal bread; 4; slices
- Peanut butter; 2; tbsp
- Bananas; 2; count
> Toast the bread, spread with peanut butter and top with sliced banana.

Kippers with brown toast | breakfast | 10 | 420 | 30 | 26 | 22 | Grilled kippers, lemon and wholemeal toast
- Kipper fillets; 2; count
- Wholemeal bread; 2; slices
- Butter; 10; g
- Lemon; 0.5; count
> Grill the kippers for 5 minutes.
> Toast and butter the bread and serve with the kippers and lemon wedges.

Protein porridge | breakfast | 10 | 400 | 30 | 52 | 8 | Oats with protein powder and berries
- Porridge oats; 100; g
- Milk; 400; ml
- Protein powder; 30; g
- Frozen berries; 100; g
> Cook the oats in the milk for 4 to 5 minutes.
> Take off the heat, stir in the protein powder and top with the berries.

Cottage cheese and fruit bowl | breakfast | 5 | 300 | 24 | 30 | 8 | Cottage cheese with pineapple and seeds
- Cottage cheese; 300; g
- Pineapple chunks; 150; g
- Mixed seeds; 20; g
> Spoon the cottage cheese into bowls and top with the pineapple and seeds.

Breakfast egg muffins | breakfast | 25 | 250 | 18 | 4 | 18 | Baked egg cups with ham, peppers and cheese, good cold too
- Eggs; 6; count
- Ham; 60; g
- Red pepper; 0.5; count
- Mature cheddar; 30; g
- Spring onions; 2; count
> Heat the oven to 180°C and grease a 6-hole muffin tin.
> Beat the eggs and stir in the chopped ham, pepper, spring onions and cheese.
> Pour into the tin and bake for 20 minutes until set.

Full English traybake | breakfast | 35 | 520 | 32 | 30 | 30 | Sausages, bacon, mushrooms, tomatoes and eggs in one tray
- Sausages; 4; count
- Back bacon; 2; slices
- Chestnut mushrooms; 150; g
- Tomatoes; 2; count
- Eggs; 2; count
- Wholemeal bread; 2; slices
> Roast the sausages at 200°C for 15 minutes.
> Add the bacon, mushrooms and halved tomatoes and roast for 10 minutes.
> Crack in the eggs and bake for 6 minutes more. Serve with toast.

Bircher muesli | breakfast | 5 | 360 | 14 | 56 | 9 | Oats soaked in apple juice with grated apple and yoghurt
- Rolled oats; 100; g
- Apple juice; 150; ml
- Apple; 1; count
- Natural yoghurt; 150; g
> Mix the oats and apple juice and leave overnight.
> Stir in the grated apple and yoghurt in the morning.

Spinach and feta omelette | breakfast,lunch | 10 | 330 | 24 | 4 | 24 | Folded omelette with wilted spinach and feta
- Eggs; 6; count
- Spinach; 80; g
- Feta; 50; g
- Olive oil; 1; tsp; staple
> Wilt the spinach in the oil and set aside.
> Beat three eggs, cook until almost set, add half the spinach and feta, fold and serve. Repeat.

Smoothie bowl | breakfast | 5 | 320 | 14 | 52 | 7 | Thick berry and banana smoothie topped with granola
- Frozen berries; 200; g
- Bananas; 1; count
- Greek yoghurt; 150; g
- Granola; 30; g
> Blend the berries, banana and yoghurt until thick.
> Pour into bowls and top with granola.

Chicken club sandwich | lunch | 10 | 480 | 38 | 40 | 18 | Chicken, bacon, lettuce and tomato on toasted wholemeal
- Cooked chicken breast; 200; g
- Back bacon; 2; slices
- Wholemeal bread; 4; slices
- Little gem lettuce; 1; count
- Tomatoes; 2; count
- Light mayonnaise; 2; tbsp
> Grill the bacon until crisp. Toast the bread.
> Spread the toast with mayonnaise, then layer the chicken, bacon, lettuce and sliced tomato.
> Top with the second slice, press down and cut in half.

Chicken pesto sandwich | lunch | 10 | 450 | 36 | 42 | 15 | Sliced chicken with pesto, rocket and tomato
- Cooked chicken breast; 200; g
- Green pesto; 2; tbsp
- Ciabatta rolls; 2; count
- Rocket; 40; g
- Tomatoes; 1; count
> Split the rolls and spread with pesto.
> Fill with the chicken, sliced tomato and rocket.

Egg mayonnaise sandwich | lunch | 15 | 410 | 20 | 38 | 19 | Soft egg mayo with cress on wholemeal
- Eggs; 4; count
- Light mayonnaise; 2; tbsp
- Wholemeal bread; 4; slices
- Cress; 1; handful
- Salt and pepper; ; ; staple
> Boil the eggs for 9 minutes, cool in cold water and peel.
> Mash with the mayonnaise, salt and pepper.
> Spread on two slices, scatter over the cress and top with the rest.

Tuna mayo and cucumber sandwich | lunch | 10 | 400 | 30 | 40 | 12 | Tuna, light mayo and crunchy cucumber
- Tinned tuna; 1; count
- Light mayonnaise; 2; tbsp
- Cucumber; 0.25; count
- Wholemeal bread; 4; slices
- Salt and pepper; ; ; staple
> Drain the tuna and mix with the mayonnaise, salt and pepper.
> Spread over two slices, top with sliced cucumber and the other slices.

Ham, cheese and pickle sandwich | lunch | 5 | 430 | 26 | 42 | 16 | A classic ploughman's in a sandwich
- Ham; 100; g
- Mature cheddar; 50; g
- Brown pickle; 2; tbsp
- Wholemeal bread; 4; slices
- Little gem lettuce; 1; count
> Spread two slices with pickle.
> Layer on the ham, sliced cheese and lettuce, then top with the other slices.

BLT on sourdough | lunch | 10 | 450 | 22 | 40 | 21 | Bacon, lettuce and tomato on toasted sourdough
- Back bacon; 6; slices
- Sourdough bread; 4; slices
- Little gem lettuce; 1; count
- Tomatoes; 2; count
- Light mayonnaise; 1; tbsp
> Grill the bacon until crisp. Toast the sourdough.
> Spread with mayonnaise and fill with lettuce, sliced tomato and bacon.

Ham and cheese toastie | lunch | 10 | 470 | 26 | 40 | 22 | Golden toastie with melted cheddar and ham
- Ham; 80; g
- Mature cheddar; 60; g
- Wholemeal bread; 4; slices
- Butter; 10; g
> Fill two sandwiches with the ham and grated cheese.
> Butter the outsides lightly and cook in a pan over a medium heat for 3 minutes a side, pressing down, until golden and melted.

Cheese and tomato toastie | lunch | 10 | 440 | 18 | 42 | 22 | Melted cheddar and tomato in crisp toast
- Mature cheddar; 70; g
- Tomatoes; 2; count
- Wholemeal bread; 4; slices
- Butter; 10; g
> Fill two sandwiches with the grated cheese and sliced tomato.
> Butter the outsides lightly and cook in a pan for 3 minutes a side until golden.

Tuna melt | lunch | 15 | 480 | 34 | 38 | 21 | Tuna and sweetcorn under bubbling cheese on toast
- Tinned tuna; 1; count
- Sweetcorn; 80; g
- Light mayonnaise; 1; tbsp
- Mature cheddar; 50; g
- Wholemeal bread; 4; slices
> Toast the bread on one side under the grill.
> Mix the tuna, sweetcorn and mayonnaise and spread on the untoasted sides.
> Top with grated cheese and grill until bubbling.

Prawn mayo sandwich | lunch | 5 | 380 | 26 | 40 | 12 | Prawns in a lemony mayo with lettuce
- Cooked prawns; 150; g
- Light mayonnaise; 2; tbsp
- Lemon; 0.5; count
- Wholemeal bread; 4; slices
- Little gem lettuce; 1; count
> Mix the prawns with the mayonnaise and a squeeze of lemon.
> Fill the bread with lettuce and the prawns.

Chicken Caesar wrap | lunch | 10 | 470 | 38 | 40 | 17 | Chicken, crisp lettuce and Caesar dressing in a wrap
- Cooked chicken breast; 200; g
- Wholemeal tortilla wraps; 2; count
- Romaine lettuce; 1; count
- Caesar dressing; 2; tbsp
- Parmesan; 15; g
> Shred the lettuce and toss with the dressing and grated Parmesan.
> Lay the chicken and lettuce down each wrap, roll up tightly and cut in half.

Falafel and hummus wrap | lunch | 10 | 480 | 16 | 58 | 20 | Warm falafel, hummus, salad and chilli sauce
- Falafel; 8; count
- Hummus; 4; tbsp
- Wholemeal tortilla wraps; 2; count
- Little gem lettuce; 1; count
- Tomatoes; 1; count
- Sweet chilli sauce; 1; tbsp
> Warm the falafel in the oven or air fryer for 8 minutes.
> Spread the wraps with hummus, add lettuce, tomato and the falafel, drizzle with chilli sauce and roll.

Turkey and cranberry wrap | lunch | 5 | 400 | 32 | 46 | 9 | Sliced turkey, cranberry and spinach
- Sliced turkey; 150; g
- Cranberry sauce; 2; tbsp
- Wholemeal tortilla wraps; 2; count
- Spinach; 40; g
- Light soft cheese; 2; tbsp
> Spread the wraps with soft cheese and cranberry sauce.
> Add the spinach and turkey, roll tightly and cut in half.

Chicken tikka wrap | lunch | 15 | 460 | 38 | 44 | 14 | Spiced chicken, yoghurt and crunchy salad
- Chicken breast; 250; g
- Tikka paste; 1; tbsp
- Wholemeal tortilla wraps; 2; count
- Natural yoghurt; 4; tbsp
- Red onion; 0.5; count
- Little gem lettuce; 1; count
> Slice the chicken, coat in the tikka paste and fry for 8 minutes until cooked through.
> Fill the wraps with lettuce, sliced onion, chicken and a spoon of yoghurt, then roll.

Hummus and roast veg pitta | lunch | 10 | 380 | 12 | 56 | 12 | Wholemeal pitta with hummus and roasted peppers
- Wholemeal pitta breads; 2; count
- Hummus; 4; tbsp
- Roasted peppers from a jar; 100; g
- Rocket; 30; g
- Feta; 30; g
> Warm the pittas and split them open.
> Spread inside with hummus and fill with peppers, rocket and crumbled feta.

Chicken and avocado sandwich | lunch | 10 | 470 | 36 | 40 | 19 | Chicken, mashed avocado and spinach on granary
- Cooked chicken breast; 180; g
- Avocado; 1; count
- Granary bread; 4; slices
- Spinach; 30; g
- Lemon; 0.5; count
> Mash the avocado with a squeeze of lemon and spread on two slices.
> Add the spinach and chicken, then top with the other slices.

Steak sandwich with onions | lunch,dinner | 20 | 560 | 42 | 46 | 22 | Seared steak and soft onions in a ciabatta
- Sirloin steak; 250; g
- Onion; 1; count
- Ciabatta rolls; 2; count
- Rocket; 30; g
- English mustard; 1; tsp
- Olive oil; 1; tsp; staple
> Slice the onion and cook it slowly in the oil for 10 minutes until soft.
> Sear the steak for 2 to 3 minutes a side, rest it, then slice thinly.
> Spread the rolls with mustard and fill with rocket, steak and onions.

Halloumi and pepper sandwich | lunch | 10 | 520 | 24 | 44 | 27 | Griddled halloumi with roasted peppers and pesto
- Halloumi; 120; g
- Roasted peppers from a jar; 80; g
- Ciabatta rolls; 2; count
- Green pesto; 1; tbsp
- Rocket; 30; g
> Slice the halloumi and griddle for 2 minutes a side until golden.
> Spread the rolls with pesto and fill with rocket, peppers and halloumi.

Salmon and cream cheese wrap | lunch | 5 | 420 | 26 | 38 | 18 | Smoked salmon, soft cheese, cucumber and dill
- Smoked salmon; 100; g
- Light soft cheese; 3; tbsp
- Wholemeal tortilla wraps; 2; count
- Cucumber; 0.25; count
- Dill; 1; tbsp
> Spread the wraps with soft cheese and scatter with dill.
> Add the salmon and cucumber batons, roll tightly and cut in half.

Chicken noodle soup | lunch,dinner | 25 | 380 | 34 | 40 | 8 | Light broth with chicken, noodles and greens
- Chicken breast; 250; g
- Chicken stock; 1000; ml
- Egg noodles; 100; g
- Carrots; 2; count
- Spring onions; 4; count
- Pak choi; 1; count
- Soy sauce; 1; tbsp
> Simmer the whole chicken breast in the stock with the sliced carrots for 15 minutes, then lift out and shred.
> Add the noodles and pak choi and cook for 4 minutes.
> Return the chicken, season with soy sauce and scatter with spring onions.

Tomato and red pepper soup | lunch | 30 | 260 | 7 | 34 | 10 | Smooth, roasted-tasting soup with crusty bread
- Tinned chopped tomatoes; 1; count
- Roasted peppers from a jar; 200; g
- Onion; 1; count
- Garlic; 2; cloves
- Vegetable stock; 500; ml
- Crusty bread; 2; slices
- Olive oil; 1; tbsp; staple
> Soften the chopped onion and garlic in the oil for 8 minutes.
> Add the tomatoes, peppers and stock and simmer for 15 minutes.
> Blend until smooth, season and serve with the bread.

Leek and potato soup | lunch | 35 | 280 | 8 | 42 | 9 | Thick, comforting and cheap
- Leeks; 2; count
- Potatoes; 400; g
- Onion; 1; count
- Vegetable stock; 900; ml
- Butter; 15; g
- Milk; 100; ml
> Slice the leeks and onion and soften in the butter for 10 minutes.
> Add the diced potatoes and stock and simmer for 20 minutes.
> Blend with the milk and season.

Butternut squash soup | lunch | 40 | 270 | 6 | 40 | 9 | Sweet squash with a little chilli and ginger
- Butternut squash; 1; count
- Onion; 1; count
- Ginger; 1; thumb
- Chilli flakes; 1; pinch; staple
- Vegetable stock; 800; ml
- Olive oil; 1; tbsp; staple
> Peel and dice the squash. Soften the onion and ginger in the oil for 5 minutes.
> Add the squash, chilli and stock and simmer for 25 minutes until tender.
> Blend until smooth and season.

Pea and ham soup | lunch | 25 | 330 | 24 | 36 | 9 | Bright green soup with shredded ham
- Frozen peas; 500; g
- Ham; 120; g
- Onion; 1; count
- Chicken stock; 800; ml
- Mint; 1; handful
> Soften the chopped onion in a little stock for 5 minutes.
> Add the peas and the rest of the stock and simmer for 8 minutes.
> Blend with the mint, then stir through the shredded ham.

Minestrone | lunch,dinner | 35 | 340 | 14 | 52 | 8 | Chunky veg, beans and pasta in tomato broth
- Onion; 1; count
- Carrots; 2; count
- Celery; 2; sticks
- Tinned chopped tomatoes; 1; count
- Cannellini beans; 1; count
- Small pasta; 60; g
- Vegetable stock; 900; ml
- Olive oil; 1; tbsp; staple
> Dice the onion, carrots and celery and soften in the oil for 10 minutes.
> Add the tomatoes, stock and drained beans and simmer for 10 minutes.
> Add the pasta and cook for 10 minutes more. Season.

Jacket potato with beans and cheese | lunch | 60 | 480 | 20 | 74 | 12 | Crisp-skinned potato, beans and cheddar
- Baking potatoes; 2; count
- Baked beans; 1; count
- Mature cheddar; 40; g
- Salt and pepper; ; ; staple
> Prick the potatoes and bake at 200°C for an hour, or microwave for 10 minutes then bake for 20.
> Heat the beans. Split the potatoes, pile on the beans and grate over the cheese.

Jacket potato with chilli | lunch,dinner | 60 | 520 | 30 | 70 | 13 | A baked potato topped with leftover chilli
- Baking potatoes; 2; count
- Leftover chilli; 300; g
- Natural yoghurt; 2; tbsp
- Spring onions; 2; count
> Bake the potatoes at 200°C for an hour, or microwave then crisp in the oven.
> Reheat the chilli until piping hot, spoon over the potatoes and top with yoghurt and spring onions.

Greek salad with chicken | lunch | 15 | 420 | 36 | 14 | 24 | Feta, olives, cucumber and grilled chicken
- Chicken breast; 250; g
- Cucumber; 0.5; count
- Tomatoes; 3; count
- Red onion; 0.5; count
- Feta; 60; g
- Kalamata olives; 40; g
- Olive oil; 1; tbsp; staple
> Grill the chicken for 12 minutes until cooked through, then slice.
> Chop the cucumber, tomatoes and onion and toss with the oil.
> Top with the chicken, crumbled feta and olives.

Tuna Niçoise salad | lunch | 20 | 400 | 34 | 22 | 19 | Tuna, egg, beans, potatoes and olives
- Tinned tuna; 1; count
- Eggs; 2; count
- New potatoes; 200; g
- Green beans; 100; g
- Little gem lettuce; 2; count
- Kalamata olives; 30; g
- Olive oil; 1; tbsp; staple
> Boil the potatoes for 12 minutes, adding the beans for the last 3. Boil the eggs for 8 minutes.
> Halve the potatoes and eggs and arrange on the lettuce with the beans, tuna and olives.
> Dress with the oil and season.

Quinoa, feta and roast veg bowl | lunch | 30 | 450 | 16 | 54 | 18 | Roast courgette, peppers and onion on quinoa
- Quinoa; 120; g
- Courgette; 1; count
- Red pepper; 1; count
- Red onion; 1; count
- Feta; 50; g
- Olive oil; 1; tbsp; staple
> Chop the veg, toss in the oil and roast at 200°C for 25 minutes.
> Cook the quinoa for 15 minutes and drain.
> Pile the veg on the quinoa and crumble over the feta.

Chicken and pesto pasta salad | lunch | 20 | 520 | 36 | 58 | 15 | Cold pasta with chicken, pesto and tomatoes
- Pasta; 150; g
- Cooked chicken breast; 180; g
- Green pesto; 2; tbsp
- Cherry tomatoes; 150; g
- Spinach; 40; g
> Cook the pasta, rinse under cold water and drain.
> Toss with the pesto, shredded chicken, halved tomatoes and spinach.

Beans on toast with egg | lunch,breakfast | 10 | 420 | 22 | 54 | 12 | Baked beans and a fried egg on wholemeal
- Baked beans; 1; count
- Eggs; 2; count
- Wholemeal bread; 4; slices
- Olive oil; 1; tsp; staple
> Heat the beans and toast the bread.
> Fry the eggs in the oil.
> Spoon the beans over the toast and top with the eggs.

Cheese on toast with tomatoes | lunch | 10 | 380 | 18 | 34 | 19 | Grilled cheddar on toast with roast tomatoes
- Mature cheddar; 70; g
- Wholemeal bread; 4; slices
- Cherry tomatoes; 150; g
- Worcestershire sauce; 1; tsp
> Grill the tomatoes for 5 minutes. Toast the bread on one side.
> Top the untoasted side with grated cheese and a few drops of Worcestershire sauce and grill until bubbling.
> Serve with the tomatoes.

Prawn and avocado salad | lunch | 10 | 360 | 26 | 12 | 23 | Prawns, avocado and leaves with a lime dressing
- Cooked prawns; 200; g
- Avocado; 1; count
- Mixed salad leaves; 100; g
- Cherry tomatoes; 150; g
- Lime; 1; count
- Olive oil; 1; tbsp; staple
> Whisk the lime juice with the oil and season.
> Toss the leaves, halved tomatoes, sliced avocado and prawns with the dressing.

Chicken burrito bowl | lunch,dinner | 25 | 560 | 40 | 64 | 15 | Rice, black beans, chicken, salsa and yoghurt
- Chicken breast; 250; g
- Rice; 120; g
- Black beans; 1; count
- Sweetcorn; 80; g
- Fajita seasoning; 1; tbsp
- Salsa; 4; tbsp
- Natural yoghurt; 4; tbsp
> Cook the rice. Slice the chicken, toss in the seasoning and fry for 8 minutes.
> Warm the drained beans and sweetcorn.
> Build bowls of rice, beans, corn and chicken, topped with salsa and yoghurt.

Leftover roast chicken salad | lunch | 10 | 380 | 34 | 18 | 18 | Use up roast chicken with apple, walnuts and leaves
- Leftover roast chicken; 200; g
- Apple; 1; count
- Walnuts; 20; g
- Mixed salad leaves; 100; g
- Wholegrain mustard; 1; tsp
- Olive oil; 1; tbsp; staple
> Whisk the mustard and oil with a splash of water.
> Toss the leaves, sliced apple, walnuts and chicken with the dressing.

Cottage cheese and crackers plate | lunch | 5 | 340 | 24 | 30 | 13 | Cottage cheese, oatcakes, cucumber and an apple
- Cottage cheese; 300; g
- Oatcakes; 6; count
- Cucumber; 0.5; count
- Cherry tomatoes; 100; g
- Apple; 1; count
> Divide everything between two plates and spoon the cottage cheese onto the oatcakes as you go.

Chicken katsu curry | dinner | 35 | 650 | 42 | 80 | 16 | Crumbed chicken with a mild curry sauce and rice
- Chicken breast; 300; g
- Panko breadcrumbs; 50; g
- Eggs; 1; count
- Rice; 140; g
- Katsu curry sauce; 200; ml
- Olive oil; 1; tbsp; staple
> Cook the rice.
> Dip the chicken in beaten egg then breadcrumbs and bake at 200°C on an oiled tray for 20 minutes.
> Warm the sauce, slice the chicken and serve over rice with the sauce.

Sticky honey garlic chicken | dinner | 30 | 580 | 42 | 70 | 12 | Chicken thighs in a honey, soy and garlic glaze
- Chicken thighs; 400; g
- Honey; 2; tbsp
- Soy sauce; 2; tbsp
- Garlic; 3; cloves
- Rice; 140; g
- Broccoli; 200; g
> Cook the rice. Brown the chicken for 8 minutes.
> Add the garlic, honey and soy and simmer for 8 minutes until sticky and cooked through.
> Steam the broccoli and serve everything with the rice.

Chicken and chorizo pasta | dinner | 25 | 650 | 44 | 70 | 20 | Tomato pasta with chicken and a little chorizo
- Pasta; 160; g
- Chicken breast; 250; g
- Chorizo; 50; g
- Tinned chopped tomatoes; 1; count
- Garlic; 2; cloves
- Spinach; 60; g
> Cook the pasta.
> Fry the diced chorizo, then the chicken, for 8 minutes. Add the garlic and tomatoes and simmer for 8 minutes.
> Stir in the spinach and the drained pasta.

Lemon and herb roast chicken thighs | dinner | 45 | 560 | 40 | 40 | 26 | Crisp thighs with new potatoes and green beans
- Chicken thighs; 4; count
- New potatoes; 400; g
- Green beans; 150; g
- Lemon; 1; count
- Dried mixed herbs; 1; tsp
- Olive oil; 1; tbsp; staple
> Toss the thighs and halved potatoes with oil, lemon juice, herbs and seasoning.
> Roast at 200°C for 40 minutes.
> Boil the beans for 4 minutes and serve alongside.

Chicken jalfrezi | dinner | 35 | 560 | 42 | 64 | 13 | Peppers, onions and chicken in a hot tomato curry
- Chicken breast; 300; g
- Jalfrezi paste; 2; tbsp
- Onion; 1; count
- Green pepper; 1; count
- Tinned chopped tomatoes; 1; count
- Rice; 140; g
> Cook the rice.
> Fry the sliced onion and pepper for 5 minutes, add the chicken and paste and cook for 5 minutes.
> Add the tomatoes and simmer for 15 minutes.

Chicken and mushroom stroganoff | dinner | 25 | 560 | 44 | 58 | 14 | Creamy paprika chicken with mushrooms and rice
- Chicken breast; 300; g
- Chestnut mushrooms; 200; g
- Onion; 1; count
- Smoked paprika; 1; tsp
- Half-fat crème fraîche; 100; ml
- Rice; 140; g
> Cook the rice. Fry the sliced onion, mushrooms and chicken for 10 minutes.
> Add the paprika and crème fraîche and simmer for 5 minutes. Serve with the rice.

Peri peri chicken with rice | dinner | 35 | 590 | 44 | 68 | 14 | Spicy chicken thighs, peppers and rice
- Chicken thighs; 400; g
- Peri peri sauce; 3; tbsp
- Red pepper; 1; count
- Rice; 140; g
- Frozen peas; 100; g
> Coat the thighs in the sauce and roast at 200°C with the sliced pepper for 30 minutes.
> Cook the rice with the peas and serve with the chicken.

Thai green chicken curry | dinner | 30 | 620 | 40 | 66 | 21 | Fragrant curry with light coconut milk
- Chicken breast; 300; g
- Thai green curry paste; 2; tbsp
- Light coconut milk; 400; ml
- Green beans; 150; g
- Rice; 140; g
- Lime; 1; count
> Cook the rice. Fry the paste for 1 minute, add the chicken and cook for 5 minutes.
> Pour in the coconut milk, add the beans and simmer for 10 minutes. Finish with lime.

Cajun chicken with sweet potato wedges | dinner | 40 | 560 | 42 | 54 | 18 | Spiced chicken, wedges and corn
- Chicken breast; 300; g
- Cajun seasoning; 2; tsp
- Sweet potatoes; 2; count
- Sweetcorn; 150; g
- Olive oil; 1; tbsp; staple
> Cut the sweet potatoes into wedges, toss with half the oil and roast at 200°C for 35 minutes.
> Rub the chicken with the seasoning and the rest of the oil and roast for the last 20 minutes.
> Warm the corn and serve.

Chicken souvlaki with tzatziki | dinner | 30 | 560 | 46 | 52 | 17 | Lemon and oregano chicken, flatbreads and tzatziki
- Chicken breast; 300; g
- Lemon; 1; count
- Dried oregano; 1; tsp
- Flatbreads; 2; count
- Tzatziki; 4; tbsp
- Tomatoes; 2; count
> Cube the chicken, toss with lemon, oregano and seasoning and grill on skewers for 12 minutes.
> Warm the flatbreads and fill with chicken, tomato and tzatziki.

Beef stew with dumplings | dinner | 150 | 640 | 46 | 56 | 25 | Slow-cooked beef and veg with fluffy dumplings
- Stewing beef; 400; g
- Carrots; 2; count
- Onion; 1; count
- Beef stock; 600; ml
- Self-raising flour; 80; g
- Suet; 40; g
> Brown the beef, then add the chopped veg and stock. Cover and simmer for 2 hours.
> Mix the flour, suet and enough water for a soft dough. Roll into six balls.
> Sit them on the stew, cover and cook for 20 minutes more.

Shepherd's pie | dinner | 60 | 600 | 38 | 56 | 24 | Lamb mince in gravy under a mash top
- Lamb mince; 400; g
- Onion; 1; count
- Carrots; 2; count
- Lamb stock; 300; ml
- Potatoes; 600; g
- Milk; 50; ml
> Brown the mince with the chopped onion and carrots, add the stock and simmer for 20 minutes.
> Boil and mash the potatoes with the milk.
> Top the mince with mash and bake at 200°C for 20 minutes.

Cottage pie | dinner | 60 | 590 | 40 | 56 | 22 | Beef mince and veg under a cheesy mash
- Lean beef mince; 400; g
- Onion; 1; count
- Carrots; 2; count
- Beef stock; 300; ml
- Potatoes; 600; g
- Mature cheddar; 30; g
> Brown the mince with the onion and carrots, add the stock and simmer for 20 minutes.
> Boil and mash the potatoes, top the mince, sprinkle with cheese and bake at 200°C for 20 minutes.

Chilli con carne | dinner | 40 | 580 | 42 | 66 | 15 | Beef and bean chilli with rice
- Lean beef mince; 400; g
- Kidney beans; 1; count
- Tinned chopped tomatoes; 1; count
- Onion; 1; count
- Chilli powder; 2; tsp
- Rice; 140; g
> Brown the mince and onion, add the chilli powder, tomatoes and beans and simmer for 25 minutes.
> Serve with rice.

Burgers with sweet potato fries | dinner | 35 | 650 | 40 | 62 | 26 | Homemade beef burgers in buns with oven fries
- Lean beef mince; 400; g
- Burger buns; 2; count
- Sweet potatoes; 2; count
- Little gem lettuce; 1; count
- Tomatoes; 1; count
> Cut the sweet potatoes into fries and roast at 200°C for 30 minutes.
> Shape the mince into two burgers, season and grill for 5 minutes a side.
> Serve in the buns with lettuce and tomato.

Beef tacos | dinner | 25 | 600 | 38 | 56 | 24 | Spiced mince in crunchy shells with salsa
- Lean beef mince; 350; g
- Taco seasoning; 1; tbsp
- Taco shells; 6; count
- Little gem lettuce; 1; count
- Salsa; 4; tbsp
- Mature cheddar; 30; g
> Brown the mince, add the seasoning and a splash of water and simmer for 5 minutes.
> Warm the shells, fill with mince, lettuce, salsa and cheese.

Meatballs in tomato sauce with spaghetti | dinner | 35 | 650 | 40 | 72 | 20 | Pork and beef meatballs in a rich tomato sauce
- Meatballs; 12; count
- Tomato passata; 500; ml
- Garlic; 2; cloves
- Spaghetti; 160; g
- Parmesan; 15; g
> Brown the meatballs, add the garlic and passata and simmer for 15 minutes.
> Cook the spaghetti and serve with the meatballs and Parmesan.

Pork chops with apple and mash | dinner | 35 | 600 | 42 | 50 | 24 | Seared chops, soft apples and mash
- Pork chops; 2; count
- Apple; 1; count
- Potatoes; 500; g
- Green beans; 150; g
- Butter; 10; g
> Boil and mash the potatoes with the butter.
> Fry the chops for 4 minutes a side, add the sliced apple and cook until soft.
> Boil the beans and serve.

Sausage and mash with onion gravy | dinner | 35 | 640 | 30 | 60 | 30 | Bangers, mash, peas and onion gravy
- Sausages; 6; count
- Potatoes; 500; g
- Onion; 1; count
- Gravy granules; 2; tbsp
- Frozen peas; 150; g
> Grill the sausages for 20 minutes. Boil and mash the potatoes.
> Fry the sliced onion until soft, add the gravy made up with boiling water.
> Cook the peas and serve.

Pulled pork baps | dinner | 30 | 600 | 38 | 58 | 22 | Ready-cooked pulled pork, slaw and soft rolls
- Pulled pork; 300; g
- Barbecue sauce; 2; tbsp
- Soft rolls; 2; count
- White cabbage; 0.25; count
- Carrots; 1; count
- Light mayonnaise; 1; tbsp
> Heat the pork with the barbecue sauce.
> Shred the cabbage and carrot and mix with the mayonnaise.
> Fill the rolls with pork and slaw.

Gammon, egg and chips | dinner | 35 | 650 | 46 | 50 | 28 | Gammon steaks with oven chips and a fried egg
- Gammon steaks; 2; count
- Oven chips; 300; g
- Eggs; 2; count
- Frozen peas; 100; g
> Bake the chips at 200°C for 25 minutes.
> Grill the gammon for 4 minutes a side and fry the eggs.
> Cook the peas and serve.

Lamb curry | dinner | 60 | 640 | 40 | 62 | 25 | Slow-simmered lamb in a rogan josh sauce
- Diced lamb; 350; g
- Rogan josh paste; 2; tbsp
- Onion; 1; count
- Tinned chopped tomatoes; 1; count
- Spinach; 80; g
- Rice; 140; g
> Brown the lamb with the onion and paste, add the tomatoes and simmer, covered, for 45 minutes.
> Stir in the spinach and serve with rice.

Baked cod with chorizo and beans | dinner | 25 | 480 | 44 | 34 | 17 | Flaky cod on smoky beans and tomatoes
- Cod fillets; 2; count
- Chorizo; 40; g
- Butter beans; 1; count
- Cherry tomatoes; 200; g
- Garlic; 2; cloves
> Fry the chorizo and garlic, add the tomatoes and beans and simmer for 5 minutes.
> Sit the cod on top, cover and cook for 10 minutes.

Fish pie | dinner | 60 | 590 | 42 | 54 | 22 | Smoked haddock, salmon and prawns under mash
- Fish pie mix; 400; g
- Cooked prawns; 100; g
- Milk; 300; ml
- Cornflour; 2; tbsp
- Potatoes; 600; g
- Frozen peas; 100; g
> Poach the fish in the milk for 5 minutes, then thicken the milk with the cornflour.
> Add the prawns and peas and spoon into a dish.
> Top with mash and bake at 200°C for 25 minutes.

Salmon with pesto and new potatoes | dinner | 25 | 600 | 40 | 40 | 30 | Pesto-topped salmon, potatoes and asparagus
- Salmon fillets; 2; count
- Green pesto; 2; tbsp
- New potatoes; 400; g
- Asparagus; 150; g
> Boil the potatoes for 15 minutes.
> Spread the salmon with pesto and roast at 200°C for 12 minutes with the asparagus.

Prawn stir-fry with noodles | dinner | 15 | 500 | 34 | 64 | 10 | Quick prawns, veg and noodles
- Raw king prawns; 250; g
- Egg noodles; 150; g
- Stir-fry vegetables; 300; g
- Soy sauce; 2; tbsp
- Ginger; 1; thumb
> Cook the noodles. Stir-fry the prawns and ginger for 3 minutes.
> Add the vegetables and noodles and toss with the soy sauce.

Tuna pasta bake | dinner | 35 | 620 | 42 | 70 | 17 | Tuna, sweetcorn and tomato pasta under cheese
- Pasta; 160; g
- Tinned tuna; 2; count
- Sweetcorn; 150; g
- Tomato passata; 400; ml
- Mature cheddar; 50; g
> Cook the pasta and mix with the tuna, sweetcorn and passata.
> Top with cheese and bake at 200°C for 20 minutes.

Haddock and chips with mushy peas | dinner | 35 | 600 | 40 | 66 | 18 | Oven-baked breaded fish and chips
- Breaded haddock fillets; 2; count
- Oven chips; 300; g
- Frozen peas; 200; g
- Lemon; 1; count
> Bake the fish and chips at 200°C for 25 minutes.
> Cook the peas, mash roughly with seasoning and serve with lemon.

Mackerel with beetroot and potato salad | dinner | 20 | 560 | 30 | 36 | 32 | Smoked mackerel, warm potatoes and beetroot
- Smoked mackerel; 150; g
- New potatoes; 400; g
- Cooked beetroot; 150; g
- Natural yoghurt; 3; tbsp
- Horseradish sauce; 1; tbsp
> Boil the potatoes for 15 minutes and halve.
> Mix the yoghurt and horseradish, toss with the potatoes and beetroot and flake over the mackerel.

Spinach and ricotta cannelloni | dinner | 45 | 580 | 26 | 60 | 25 | Pasta tubes filled with spinach and ricotta
- Cannelloni tubes; 10; count
- Ricotta; 250; g
- Spinach; 200; g
- Tomato passata; 500; ml
- Mozzarella; 60; g
> Wilt the spinach, squeeze dry and mix with the ricotta.
> Fill the tubes, lay in a dish, pour over the passata and top with mozzarella.
> Bake at 190°C for 30 minutes.

Vegetable stir-fry with tofu | dinner | 20 | 480 | 26 | 54 | 16 | Crispy tofu, veg and rice in a soy ginger sauce
- Firm tofu; 280; g
- Stir-fry vegetables; 300; g
- Rice; 120; g
- Soy sauce; 2; tbsp
- Ginger; 1; thumb
- Olive oil; 1; tbsp; staple
> Cook the rice. Cube the tofu and fry in the oil until golden.
> Add the ginger and vegetables, stir-fry for 4 minutes and toss with the soy sauce.

Halloumi and vegetable traybake | dinner | 35 | 600 | 26 | 44 | 34 | Roast peppers, courgettes and chickpeas with halloumi
- Halloumi; 200; g
- Red pepper; 1; count
- Courgette; 1; count
- Chickpeas; 1; count
- Red onion; 1; count
- Olive oil; 1; tbsp; staple
> Chop the veg, toss with the drained chickpeas and oil and roast at 200°C for 20 minutes.
> Add the sliced halloumi and roast for 10 minutes more.

Mushroom and spinach pasta | dinner | 20 | 520 | 20 | 74 | 15 | Creamy mushroom pasta with garlic and spinach
- Pasta; 160; g
- Chestnut mushrooms; 250; g
- Garlic; 2; cloves
- Half-fat crème fraîche; 100; ml
- Spinach; 60; g
- Parmesan; 15; g
> Cook the pasta. Fry the mushrooms and garlic for 6 minutes.
> Stir in the crème fraîche and spinach, toss with the pasta and top with Parmesan.

Sweet potato and black bean curry | dinner | 35 | 520 | 16 | 80 | 13 | Mild curry with sweet potato, beans and spinach
- Sweet potatoes; 2; count
- Black beans; 1; count
- Curry paste; 2; tbsp
- Light coconut milk; 200; ml
- Spinach; 60; g
- Rice; 100; g
> Cook the rice. Fry the paste, add the diced sweet potato and coconut milk and simmer for 20 minutes.
> Add the drained beans and spinach and heat through.

Vegetable fajitas | dinner | 25 | 520 | 18 | 72 | 16 | Peppers, onions and beans in warm tortillas
- Red pepper; 2; count
- Onion; 1; count
- Black beans; 1; count
- Fajita seasoning; 1; tbsp
- Wholemeal tortilla wraps; 4; count
- Natural yoghurt; 4; tbsp
> Fry the sliced peppers and onion for 8 minutes, add the seasoning and drained beans.
> Fill the warm wraps and top with yoghurt.

Roast chicken dinner | dinner | 90 | 650 | 50 | 52 | 25 | Roast chicken, potatoes, veg and gravy
- Whole chicken; 1; count
- Potatoes; 600; g
- Carrots; 3; count
- Broccoli; 200; g
- Gravy granules; 2; tbsp
- Olive oil; 1; tbsp; staple
> Roast the chicken at 190°C for 80 minutes until the juices run clear. Keep the leftovers for lunches.
> Parboil the potatoes, toss in oil and roast for 45 minutes.
> Boil the carrots and broccoli and make up the gravy.

Beef and ale pie | dinner | 120 | 680 | 44 | 58 | 28 | Slow-cooked beef in ale under puff pastry
- Stewing beef; 400; g
- Ale; 250; ml
- Onion; 1; count
- Chestnut mushrooms; 150; g
- Puff pastry; 160; g
> Brown the beef, add the onion, mushrooms and ale, cover and simmer for 90 minutes.
> Spoon into a dish, top with pastry and bake at 200°C for 25 minutes.

Pad Thai with prawns | dinner | 25 | 580 | 32 | 76 | 16 | Rice noodles, prawns, egg and peanuts
- Rice noodles; 150; g
- Raw king prawns; 200; g
- Eggs; 2; count
- Beansprouts; 150; g
- Pad Thai sauce; 4; tbsp
- Peanuts; 20; g
> Soak the noodles. Stir-fry the prawns for 2 minutes, push aside and scramble the eggs.
> Add the noodles, beansprouts and sauce and toss. Top with chopped peanuts.

Chicken satay noodles | dinner | 25 | 620 | 44 | 64 | 20 | Chicken and noodles in a peanut and lime sauce
- Chicken breast; 300; g
- Egg noodles; 150; g
- Peanut butter; 2; tbsp
- Soy sauce; 2; tbsp
- Lime; 1; count
- Stir-fry vegetables; 200; g
> Cook the noodles. Stir-fry the sliced chicken for 6 minutes, add the vegetables.
> Whisk the peanut butter, soy, lime and a little water, add with the noodles and toss.

Chicken and sweetcorn risotto | dinner | 35 | 580 | 40 | 72 | 13 | Creamy risotto with chicken, corn and peas
- Arborio rice; 150; g
- Chicken breast; 250; g
- Sweetcorn; 100; g
- Frozen peas; 100; g
- Chicken stock; 900; ml
- Parmesan; 20; g
> Fry the diced chicken for 5 minutes, add the rice and stir for 1 minute.
> Add the hot stock a ladle at a time over 20 minutes, stirring.
> Stir in the corn, peas and Parmesan.

Turkey meatball traybake | dinner | 35 | 520 | 40 | 44 | 18 | Turkey meatballs roasted with peppers and gnocchi
- Turkey mince; 400; g
- Gnocchi; 250; g
- Red pepper; 1; count
- Cherry tomatoes; 200; g
- Dried oregano; 1; tsp
- Olive oil; 1; tbsp; staple
> Roll the mince with the oregano into small balls.
> Toss with the gnocchi, sliced pepper, tomatoes and oil and roast at 200°C for 25 minutes.

Banana and peanut butter overnight oats | breakfast | 5 | 420 | 17 | 56 | 14 | Oats soaked with milk, banana and a swirl of peanut butter
- Rolled oats; 100; g
- Milk; 300; ml
- Bananas; 1; count
- Peanut butter; 2; tbsp
> Mash half the banana and stir it into the oats and milk with the peanut butter.
> Leave in the fridge overnight and top with the rest of the banana, sliced.

Banana bread slice with yoghurt | breakfast | 5 | 340 | 11 | 48 | 11 | A thick slice of banana bread with Greek yoghurt and berries
- Banana bread; 2; slices
- Greek yoghurt; 150; g
- Frozen berries; 100; g
> Toast the banana bread lightly.
> Serve with the yoghurt and berries.

Banana and cinnamon yoghurt bowl | breakfast | 5 | 300 | 18 | 40 | 7 | Greek yoghurt, sliced banana, cinnamon and a few oats
- Greek yoghurt; 300; g
- Bananas; 2; count
- Rolled oats; 30; g
- Ground cinnamon; 1; tsp
- Honey; 1; tsp
> Spoon the yoghurt into bowls.
> Top with sliced banana, oats, cinnamon and honey.

Banana protein shake | breakfast | 5 | 390 | 30 | 46 | 8 | Milk, banana, protein powder and oats, blended
- Milk; 500; ml
- Bananas; 2; count
- Protein powder; 40; g
- Rolled oats; 30; g
> Blend everything until smooth and serve straight away.

Banana French toast | breakfast | 15 | 430 | 18 | 58 | 14 | Eggy bread with caramelised banana
- Eggs; 3; count
- Milk; 60; ml
- Wholemeal bread; 4; slices
- Bananas; 2; count
- Butter; 10; g
- Ground cinnamon; 1; tsp
> Beat the eggs, milk and cinnamon and soak the bread in it.
> Fry the bread in the butter for 2 to 3 minutes a side, then fry the sliced banana for a minute.
> Serve the toast topped with the banana.

Chocolate banana porridge | breakfast | 10 | 390 | 15 | 60 | 9 | Porridge with cocoa and banana
- Porridge oats; 100; g
- Milk; 400; ml
- Bananas; 1; count
- Cocoa powder; 1; tbsp
> Cook the oats in the milk with the cocoa for 4 to 5 minutes.
> Top with sliced banana.


Avocado and egg toast | breakfast | 10 | 420 | 18 | 30 | 25 | Smashed avocado and a poached egg on sourdough
- Sourdough bread; 2; slices
- Avocado; 1; count
- Eggs; 2; count
- Lemon; 0.5; count
- Chilli flakes; 1; pinch
> Poach the eggs for 3 minutes.
> Mash the avocado with lemon juice, spread on the toast and top with the eggs and chilli.

Greek yoghurt with honey and walnuts | breakfast | 5 | 310 | 18 | 22 | 17 | Thick yoghurt, honey and toasted walnuts
- Greek yoghurt; 300; g
- Walnuts; 30; g
- Honey; 2; tsp
> Spoon the yoghurt into bowls and top with the walnuts and honey.

Apple and cinnamon porridge | breakfast | 10 | 360 | 13 | 58 | 8 | Porridge with grated apple and cinnamon
- Porridge oats; 100; g
- Milk; 400; ml
- Apple; 1; count
- Ground cinnamon; 1; tsp
> Cook the oats in the milk for 4 to 5 minutes with half the apple, grated.
> Top with the rest of the apple and the cinnamon.

Granola with milk and berries | breakfast | 5 | 380 | 13 | 54 | 12 | Crunchy granola, cold milk and berries
- Granola; 100; g
- Milk; 300; ml
- Frozen berries; 100; g
> Pour the granola into bowls with the milk and top with the berries.



Tuna mayo jacket potato | lunch | 70 | 450 | 30 | 55 | 12 | Baked potato with tuna, sweetcorn and light mayo
- Baking potato; 1; count
- Tinned tuna; 1; tin
- Sweetcorn; 50; g
- Light mayonnaise; 1; tbsp
> Bake the potato at 200°C for an hour, or microwave for 8 minutes then crisp in the oven.
> Mix the tuna, sweetcorn and mayo and pile into the potato.

Hummus and falafel wrap | lunch | 10 | 470 | 16 | 58 | 19 | Falafel, hummus and salad in a wrap
- Tortilla wraps; 1; count
- Falafel; 4; count
- Hummus; 2; tbsp
- Little gem lettuce; 0.5; count
- Tomatoes; 1; count
> Warm the falafel.
> Spread the wrap with hummus, add the falafel and salad and roll up.

Egg mayo sandwich | lunch | 10 | 400 | 20 | 34 | 20 | Chopped egg and light mayo with cress on wholemeal
- Eggs; 2; count
- Light mayonnaise; 1; tbsp
- Wholemeal bread; 2; slices
- Cress; 1; tbsp
> Hard-boil the eggs for 9 minutes, cool and chop.
> Mix with the mayo and cress and fill the sandwich.

Chicken Caesar salad | lunch | 15 | 430 | 40 | 18 | 22 | Chicken, romaine, parmesan and croutons with a light dressing
- Cooked chicken breast; 150; g
- Romaine lettuce; 1; count
- Parmesan; 15; g
- Croutons; 20; g
- Caesar dressing; 1; tbsp
> Toss the torn lettuce with the dressing.
> Top with sliced chicken, parmesan and croutons.


Tomato soup with cheese toast | lunch | 15 | 410 | 16 | 50 | 16 | Tomato soup and a slice of cheese on toast
- Tomato soup; 1; tin
- Wholemeal bread; 2; slices
- Mature cheddar; 40; g
> Heat the soup.
> Grill the cheese on the toast and serve on the side.

Leftover chicken noodle soup | lunch | 15 | 380 | 30 | 44 | 8 | Quick broth with noodles, chicken and greens
- Chicken stock cube; 1; count
- Egg noodles; 100; g
- Cooked chicken breast; 120; g
- Pak choi; 1; count
- Soy sauce; 1; tbsp
> Bring 800 ml of water to the boil with the stock cube and soy.
> Add the noodles for 4 minutes, then the chicken and pak choi for 2 more.


Quinoa and roast veg bowl | lunch | 30 | 440 | 14 | 58 | 16 | Quinoa with roasted peppers, courgette and feta
- Quinoa; 120; g
- Red pepper; 1; count
- Courgette; 1; count
- Feta; 60; g
- Olive oil; 1; tbsp; staple
> Roast the chopped pepper and courgette in the oil at 200°C for 25 minutes.
> Cook the quinoa for 15 minutes, then top with the veg and crumbled feta.

Banana and peanut butter wrap | lunch | 5 | 410 | 13 | 54 | 16 | A quick wrap with peanut butter, banana and a drizzle of honey
- Tortilla wraps; 1; count
- Peanut butter; 1; tbsp
- Bananas; 1; count
- Honey; 1; tsp
> Spread the wrap with peanut butter, add the banana and honey, and roll up.

Turkey and cranberry sandwich | lunch | 5 | 390 | 30 | 46 | 9 | Sliced turkey, cranberry sauce and spinach on wholemeal
- Wholemeal bread; 2; slices
- Sliced turkey; 80; g
- Cranberry sauce; 1; tbsp
- Spinach; 20; g
> Fill the bread with the turkey, cranberry and spinach.


Beef chilli with rice | dinner | 40 | 620 | 40 | 70 | 18 | Lean mince chilli with kidney beans and rice
- Lean beef mince; 300; g
- Kidney beans; 1; tin
- Tinned chopped tomatoes; 1; count
- Onion; 1; count
- Chilli powder; 2; tsp
- Basmati rice; 150; g
> Brown the mince with the chopped onion, then add the chilli powder.
> Add the tomatoes and beans and simmer for 25 minutes.
> Serve with the cooked rice.

Baked cod with potatoes and peas | dinner | 35 | 480 | 38 | 52 | 12 | Lemony baked cod with new potatoes and peas
- Cod fillets; 2; count
- New potatoes; 400; g
- Frozen peas; 150; g
- Lemon; 1; count
- Olive oil; 1; tbsp; staple
> Boil the potatoes for 15 minutes.
> Bake the cod with lemon and oil at 200°C for 12 minutes, and cook the peas for 3.


Pesto pasta with chicken | dinner | 20 | 620 | 42 | 66 | 20 | Penne with pesto, chicken and cherry tomatoes
- Penne; 200; g
- Chicken breasts; 2; count
- Green pesto; 2; tbsp
- Cherry tomatoes; 150; g
> Cook the pasta.
> Fry the sliced chicken for 8 minutes, then toss with the pasta, pesto and halved tomatoes.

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
    # kcal should agree with the macros (4/4/9 a gram) to within 12% (Tommy, 09/12: 37 to ~127 recipes).
    assert abs(4 * float(p) + 4 * float(c) + 9 * float(f) - int(kcal)) <= 0.12 * int(kcal), title
    recipes.append({"id": str(uuid.uuid5(NS, title)), "title": title, "minutes": int(minutes),
                    "kcalPerServing": int(kcal), "servings": 2, "ingredients": ingredients, "method": method,
                    "pitch": pitch, "mealTypes": meals.split(","), "proteinG": float(p), "carbsG": float(c),
                    "fatG": float(f)})
assert len({r["title"] for r in recipes}) == len(recipes)
out = pathlib.Path(__file__).resolve().parent.parent / "Larder/Resources/recipe-book.json"
out.write_text(json.dumps(recipes, indent=1, ensure_ascii=False) + "\n")
print(len(recipes), "recipes ->", out)
