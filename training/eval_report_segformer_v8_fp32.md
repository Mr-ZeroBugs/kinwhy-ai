# Evaluation Report: `segformer_v8_fp32.onnx` (v8, TTA=False)

## 1. Overall & Stratified Summary (Product Pass Rates)

| Dataset Slice | N | Plate mIoU (Macro Dish) | 2:1:1 MAE (Mean / Med) | `<= 5 pp` | `<= 10 pp` | `> 20 pp` |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: |
| **FoodCal Real Plates** (`foodcal_test`) | 66 | 69.76% (70.01%) | 3.19 / 1.98 pp | 78.8% | 95.5% | 0.0% |
| **Thai Everyday Clean** (`thai_everyday_clean`) | 105 | 80.94% (64.12%) | 3.91 / 1.6 pp | 76.2% | 88.6% | 2.9% |
| **THFOOD-50 All Test** (`thai_test`) | 149 | 74.81% (59.12%) | 7.23 / 2.73 pp | 64.4% | 77.2% | 10.1% |
| **THFOOD-50 Daily Dishes** (`thai_daily_test`) | 110 | 59.31% (55.37%) | 7.88 / 3.0 pp | 61.8% | 76.4% | 11.8% |
| **Thai Complex (Soup / Mixed / Curry)** (`thai_complex_soup_mixed`) | 44 | 54.36% (55.71%) | 15.17 / 9.8 pp | 36.4% | 50.0% | 27.3% |
| **FoodSeg103 Val** (`foodseg103_val`) | 2135 | 77.9% | 8.3 / 2.6 pp | 60.1% | 73.1% | 14.1% |

- **UECFoodPix (`n=1000`):** `food_IoU = 87.29%` | **Non-food reject (`n=300`):** `100.0%` | **THFOOD food gate (`n=50`):** `100.0%` | **CPU median:** `610.5 ms`

## 2. Per-Class Honest Diagnostics (`thai_test`: Micro vs Macro Per-Dish IoU)

- Overall `class_mIoU`: **Micro `59.92%`** | **Macro Per-Dish `45.76%`** *(1 dish = 1 equal vote)*

| Class | Micro IoU | Macro Dish IoU (Dishes) | Top Confusions (`GT -> Pred`) | Worst Culprit Dishes |
| :--- | :---: | :---: | :--- | :--- |
| `background` | 85.18% | 85.51% (`50`) | `liquid` (4.3%), `animal_protein` (2.2%) | Joke (24.3%, gt=8957/pr=18049), BitterMelonSoup (42.8%, gt=4550/pr=10054), TomKhaGai (54.9%, gt=23597/pr=16824) |
| `rice` | 66.68% | 72.7% (`13`) | `background` (20.7%), `animal_protein` (2.5%) | Joke (33.2%, gt=20341/pr=12027), GaengKeawWan (52.4%, gt=860/pr=451), PhatKaphrao (72.2%, gt=1921/pr=1863) |
| `other_starch` | 37.58% | 31.55% (`18`) | `vegetable` (13.9%), `animal_protein` (11.8%) | GaengKeawWan (0.0%, gt=0/pr=1959), MassamanGai (0.0%, gt=1026/pr=0), PorkStickyNoodles (0.0%, gt=0/pr=3234) |
| `animal_protein` | 78.74% | 68.77% (`47`) | `vegetable` (2.8%), `egg` (2.6%) | KaiJeowMooSaap (0.0%, gt=0/pr=3198), KaiThoon (0.0%, gt=275/pr=0), TomKhaGai (0.0%, gt=283/pr=1726) |
| `egg` | 61.93% | 46.08% (`23`) | `animal_protein` (14.2%), `vegetable` (3.0%) | BooPadPongali (0.0%, gt=8988/pr=0), Dumpling (0.0%, gt=41/pr=6466), FriedMusselPancakes (0.0%, gt=0/pr=956) |
| `plant_protein` | 31.09% | 30.36% (`7`) | `animal_protein` (23.5%), `other_starch` (16.3%) | EggsStewed (0.0%, gt=2092/pr=187), Yentafo (0.0%, gt=696/pr=0), KkaoKlukKaphi (1.4%, gt=7/pr=509) |
| `vegetable` | 71.56% | 60.8% (`48`) | `animal_protein` (9.4%), `other_starch` (5.3%) | Dumpling (0.0%, gt=59/pr=3751), KhaoNiewMaMuang (0.0%, gt=252/pr=0), BooPadPongali (16.9%, gt=2024/pr=436) |
| `fruit` | 76.59% | 19.51% (`5`) | `background` (2.9%) | KkaoKlukKaphi (3.1%, gt=271/pr=1235), KhaoNiewMaMuang (93.2%, gt=8489/pr=9034) |
| `sweets` | 56.62% | 24.07% (`3`) | `fruit` (20.0%), `egg` (7.0%) | Roast_duck (0.0%, gt=0/pr=250), KhaoNiewMaMuang (72.2%, gt=1436/pr=1042) |
| `liquid` | 33.27% | 18.21% (`24`) | `background` (37.2%), `animal_protein` (4.2%) | BooPadPongali (0.0%, gt=0/pr=1395), CurriedFishCake (0.0%, gt=0/pr=322), FriedKale (0.0%, gt=0/pr=3741) |

## 3. Per-Dish 2:1:1 MAE Breakdown (`thai_test`)

### Top 15 Best Everyday / Clean Dishes

| Dish | 2:1:1 MAE | | Worst Dish | 2:1:1 MAE |
| :--- | :---: | :---: | :--- | :---: |
| GoongPao | 0.0 pp | | TomKhaGai | 24.7 pp |
| PadPakBung | 0.0 pp | | TomYumGoong | 23.6 pp |
| Roast_fish | 0.0 pp | | YamWoonSen | 23.3 pp |
| EggsStewed | 0.6 pp | | Joke | 23.0 pp |
| CurriedFishCake | 0.7 pp | | FriedMusselPancakes | 22.6 pp |
| KuaKling | 1.1 pp | | MassamanGai | 21.8 pp |
| KhaoMooTodGratiem | 1.2 pp | | Suki | 18.6 pp |
| KhaoNiewMaMuang | 1.2 pp | | FriedKale | 16.8 pp |
| Somtam | 1.2 pp | | PorkStickyNoodles | 16.5 pp |
| GaiYang | 1.3 pp | | Roast_duck | 9.7 pp |
| KaiThoon | 1.3 pp | | GaengKeawWan | 9.4 pp |
| KaoMooDang | 1.4 pp | | GoongObWoonSen | 9.4 pp |
| StewedPorkLeg | 1.5 pp | | Yentafo | 9.3 pp |
| NamTokMoo | 1.7 pp | | KuayJab | 8.9 pp |
| KaiJeowMooSaap | 1.8 pp | | PadPakRuamMit | 8.7 pp |
