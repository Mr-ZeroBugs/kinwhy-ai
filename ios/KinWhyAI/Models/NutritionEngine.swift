import Foundation

enum ProfileId: String, Codable, CaseIterable, Identifiable {
    case standard
    case active
    case endurance

    var id: String { rawValue }
}

enum MealType: String, Codable, CaseIterable, Identifiable {
    case main_meal
    case snack
    case drink

    var id: String { rawValue }
}

struct PlateRatio: Codable, Hashable {
    var veg: Double
    var carb: Double
    var protein: Double
}

struct PlateProfile: Identifiable {
    let id: ProfileId
    let code: String
    let labelTh: String
    let shortTh: String
    let sourceTh: String
    let target: PlateRatio
}

struct PlateReading {
    let foodCoverage: Double
    let liquidCoverage: Double
    let fruitPct: Double
    let ratio: PlateRatio
    let score: Int?
    let profile: ProfileId
    let target: PlateRatio
}

struct DailyMealInput {
    let ratio: PlateRatio
    let weight: Double?
    let mealType: MealType?
}

struct DailyBalanceResult {
    let ratio: PlateRatio
    let score: Int
    let profile: ProfileId
    let target: PlateRatio
    let mealCount: Int
    let totalWeight: Double
    let delta: PlateRatio
    let nextMeal: String
}

enum NutritionEngine {
    static let defaultProfile: ProfileId = .standard
    static let profileOrder: [ProfileId] = [.standard, .active, .endurance]
    static let minFoodCoverage: Double = 0.02

    static let profiles: [ProfileId: PlateProfile] = [
        .standard: PlateProfile(
            id: .standard,
            code: "2:1:1",
            labelTh: "ทั่วไป / เบาหวาน / ผู้สูงอายุ",
            shortTh: "ทั่วไป · เบาหวาน · สูงวัย",
            sourceTh: "กรมอนามัย / สสส., ADA Diabetes Plate 2025, Harvard Plate",
            target: PlateRatio(veg: 50, carb: 25, protein: 25)
        ),
        .active: PlateProfile(
            id: .active,
            code: "1.5:1.5:1",
            labelTh: "ออกกำลังกายประจำ",
            shortTh: "ออกกำลังกายประจำ",
            sourceTh: "USOPC & UCCS Athlete's Plate® (Moderate)",
            target: PlateRatio(veg: 37.5, carb: 37.5, protein: 25)
        ),
        .endurance: PlateProfile(
            id: .endurance,
            code: "1:2:1",
            labelTh: "ซ้อมหนัก / นักกีฬา",
            shortTh: "ซ้อมหนัก · นักกีฬา",
            sourceTh: "USOPC & UCCS Athlete's Plate® (Hard)",
            target: PlateRatio(veg: 25, carb: 50, protein: 25)
        )
    ]

    static let classNamesTh: [String: String] = [
        "rice": "ข้าว",
        "other_starch": "เส้น ขนมปัง มันฝรั่ง",
        "animal_protein": "เนื้อสัตว์ ปลา อาหารทะเล",
        "egg": "ไข่",
        "plant_protein": "เต้าหู้ ถั่ว",
        "vegetable": "ผัก",
        "fruit": "ผลไม้",
        "mixed_dish": "อาหารคลุก",
        "sweets": "ขนมหวาน",
        "liquid": "น้ำซุป เครื่องดื่ม"
    ]

    private struct GroupSplit {
        var veg: Double = 0
        var carb: Double = 0
        var protein: Double = 0
        var fruit: Double = 0
    }

    private static let classToGroup: [String: GroupSplit] = [
        "rice": GroupSplit(carb: 1),
        "other_starch": GroupSplit(carb: 1),
        "sweets": GroupSplit(carb: 1),
        "animal_protein": GroupSplit(protein: 1),
        "egg": GroupSplit(protein: 1),
        "plant_protein": GroupSplit(protein: 1),
        "vegetable": GroupSplit(veg: 1),
        "fruit": GroupSplit(fruit: 1),
        "mixed_dish": GroupSplit(veg: 0.1, carb: 0.65, protein: 0.25)
    ]

    static func getProfile(_ id: ProfileId = defaultProfile) -> PlateProfile {
        profiles[id] ?? profiles[defaultProfile]!
    }

    static func getProfile(raw: String?) -> PlateProfile {
        let key = (raw ?? defaultProfile.rawValue).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return getProfile(ProfileId(rawValue: key) ?? defaultProfile)
    }

    static func mealWeight(for type: MealType?) -> Double {
        switch type {
        case .snack, .drink:
            return 0.35
        case .main_meal, .none:
            return 1.0
        }
    }

    static func mealWeight(raw: String?) -> Double {
        let key = (raw ?? "main_meal").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return mealWeight(for: MealType(rawValue: key))
    }

    private static func r1(_ x: Double) -> Double {
        (x * 10.0).rounded() / 10.0
    }

    private static func r2(_ x: Double) -> Double {
        (x * 100.0).rounded() / 100.0
    }

    static func scoreRatio(_ ratio: PlateRatio, profile: ProfileId = defaultProfile) -> Int {
        let target = getProfile(profile).target
        let d = abs(ratio.veg - target.veg)
            + abs(ratio.carb - target.carb)
            + abs(ratio.protein - target.protein)
        return Int(max(0.0, 100.0 * (1.0 - d / 150.0)).rounded())
    }

    static func plateArea(classAreas: [String: Double], profile: ProfileId = defaultProfile) -> PlateReading {
        let prof = getProfile(profile)
        var g = GroupSplit()
        var food = 0.0
        var liquid = 0.0

        for (name, f0) in classAreas {
            let f = max(0.0, f0)
            if name == "background" || f == 0 { continue }
            if name == "liquid" {
                liquid += f
                continue
            }
            guard let split = classToGroup[name] else { continue }
            food += f
            g.veg += f * split.veg
            g.carb += f * split.carb
            g.protein += f * split.protein
            g.fruit += f * split.fruit
        }

        let main = g.veg + g.carb + g.protein
        var ratio = PlateRatio(veg: 0, carb: 0, protein: 0)
        var score: Int? = nil
        if main > 0 {
            ratio = PlateRatio(
                veg: r1((g.veg / main) * 100.0),
                carb: r1((g.carb / main) * 100.0),
                protein: r1((g.protein / main) * 100.0)
            )
            score = scoreRatio(ratio, profile: prof.id)
        }
        let total = g.protein + g.carb + g.veg + g.fruit
        let fruitPct = total > 0 ? r1((g.fruit / total) * 100.0) : 0.0

        return PlateReading(
            foodCoverage: food + liquid,
            liquidCoverage: liquid,
            fruitPct: fruitPct,
            ratio: ratio,
            score: score,
            profile: prof.id,
            target: prof.target
        )
    }

    static func isFood(plate: PlateReading, foodProb: Double) -> Bool {
        foodProb >= 0.5 && plate.foodCoverage >= minFoodCoverage
    }

    static func advice(for plate: PlateReading, profile: ProfileId? = nil) -> [String] {
        guard plate.score != nil else { return [] }
        let prof = getProfile(profile ?? plate.profile)
        let t = prof.target
        let rv = Int(floor(plate.ratio.veg + 0.5))
        let rc = Int(floor(plate.ratio.carb + 0.5))
        let rp = Int(floor(plate.ratio.protein + 0.5))

        var tips: [String] = []
        if prof.id == .standard {
            if rv < 35 {
                tips.append("ผักมีแค่ \(rv)% ของจาน (เป้าหมายครึ่งจาน) ลองเพิ่มผักอีก 1-2 ทัพพี")
            }
            if rc > 35 {
                tips.append("ข้าว-แป้งกินพื้นที่ \(rc)% ของจาน (เป้าหมาย 1 ใน 4) ลองลดข้าวลง หรือเปลี่ยนเป็นข้าวกล้อง")
            }
            if rp < 15 {
                tips.append("โปรตีนน้อยไป ลองเพิ่มไข่ ปลา อกไก่ หรือเต้าหู้")
            } else if rp > 35 {
                tips.append("เนื้อสัตว์ \(rp)% ของจาน มากกว่าเป้า 1 ใน 4 ลองเพิ่มผักแทน")
            }
        } else {
            if Double(rv) < t.veg - 15 {
                tips.append("ผักมีแค่ \(rv)% ของจาน (เป้า \(prof.code) คือ \(formatPct(t.veg))%) ลองเพิ่มผักอีก 1-2 ทัพพี")
            }
            if Double(rc) > t.carb + 10 {
                tips.append("ข้าว-แป้งกินพื้นที่ \(rc)% ของจาน (เป้า \(prof.code) คือ \(formatPct(t.carb))%) ลองลดข้าวลงเล็กน้อย")
            } else if Double(rc) < t.carb - 15 {
                tips.append("ข้าว-แป้งมี \(rc)% ของจาน น้อยกว่าเป้า \(prof.code) (\(formatPct(t.carb))%) เติมข้าวหรือแป้งเพิ่มได้")
            }
            if Double(rp) < t.protein - 10 {
                tips.append("โปรตีนน้อยไป ลองเพิ่มไข่ ปลา อกไก่ หรือเต้าหู้")
            } else if Double(rp) > t.protein + 10 {
                tips.append("เนื้อสัตว์ \(rp)% ของจาน มากกว่าเป้า \(formatPct(t.protein))% ลองเพิ่มผักแทน")
            }
        }

        if tips.isEmpty {
            tips.append(
                prof.id == .standard
                    ? "สัดส่วนจานนี้ใกล้เคียง 2:1:1 ดีแล้ว"
                    : "สัดส่วนจานนี้ใกล้เคียงโปรไฟล์ \(prof.code) ดีแล้ว"
            )
        }
        return tips
    }

    static func scoreWord(_ s: Int) -> String {
        if s >= 85 { return "สมดุลดีมาก" }
        if s >= 70 { return "ค่อนข้างสมดุล" }
        if s >= 50 { return "เกือบแล้ว ปรับอีกนิด" }
        return "ยังไม่สมดุล"
    }

    static func plateSummaryTitle(_ ratio: PlateRatio) -> String {
        let hasVeg = ratio.veg >= 15
        let hasCarb = ratio.carb >= 15
        let hasProt = ratio.protein >= 15

        if hasVeg && hasCarb && hasProt { return "ครบ 3 หมวด" }
        if hasVeg && hasProt && !hasCarb { return "ผัก + โปรตีน" }
        if hasVeg && hasCarb && !hasProt { return "ผัก + แป้ง" }
        if hasCarb && hasProt && !hasVeg { return "แป้ง + โปรตีน" }

        if ratio.veg >= ratio.carb && ratio.veg >= ratio.protein {
            return "เน้นผัก"
        }
        if ratio.protein >= ratio.carb {
            return "เน้นโปรตีน"
        }
        return "เน้นแป้ง"
    }

    static func dominantGroup(_ ratio: PlateRatio) -> String {
        if ratio.veg >= 15 && ratio.carb >= 15 && ratio.protein >= 15 {
            return "balanced"
        }
        if ratio.veg >= ratio.carb && ratio.veg >= ratio.protein {
            return "veg"
        }
        if ratio.protein >= ratio.carb {
            return "protein"
        }
        return "carb"
    }

    static func nextMealTip(ratio: PlateRatio, profile: ProfileId = defaultProfile) -> String {
        let prof = getProfile(profile)
        let t = prof.target
        let dv = ratio.veg - t.veg
        let dc = ratio.carb - t.carb
        let dp = ratio.protein - t.protein

        if dv <= -8 && dc >= 8 {
            return "วันนี้แป้งเกินเป้าและผักยังขาด มื้อถัดไปลองลดข้าวลงครึ่งหนึ่งแล้วเพิ่มผัก 1-2 ทัพพี"
        }
        if dv <= -8 {
            return "วันนี้ผักยังขาดจากเป้า ลองเพิ่มผักอีก 1-2 ทัพพีในมื้อถัดไป (เช่น ผัดผัก ต้มจืด หรือสลัด)"
        }
        if dp <= -8 {
            return "วันนี้โปรตีนยังน้อยกว่าเป้า มื้อถัดไปลองเติมไข่ ปลา อกไก่ หรือเต้าหู้เพิ่ม"
        }
        if dc <= -8 {
            return "วันนี้ข้าว-แป้งยังน้อยกว่าเป้า มื้อถัดไปเติมข้าวหรือแป้งเพิ่มเพื่อให้พลังงานพอดี"
        }
        if dc >= 8 {
            return "วันนี้ข้าว-แป้งเกินเป้าเล็กน้อย มื้อถัดไปลองลดข้าวและเน้นกับข้าวที่มีผักกับโปรตีน"
        }
        if dp >= 8 {
            return "วันนี้โปรตีนค่อนข้างสูง มื้อถัดไปลองเน้นผักให้มากขึ้นเพื่อให้สมดุลตลอดวัน"
        }
        return "ภาพรวมวันนี้สมดุลใกล้เคียงเป้า \(prof.code) ดีมาก รักษาสัดส่วนนี้ต่อในมื้อถัดไปได้เลย"
    }

    static func dailyBalance(meals: [DailyMealInput], profile: ProfileId = defaultProfile) -> DailyBalanceResult? {
        let prof = getProfile(profile)
        let t = prof.target
        var sumV = 0.0
        var sumC = 0.0
        var sumP = 0.0
        var wSum = 0.0
        var count = 0

        for m in meals {
            let veg = max(0.0, m.ratio.veg)
            let carb = max(0.0, m.ratio.carb)
            let prot = max(0.0, m.ratio.protein)
            if veg + carb + prot <= 0 { continue }
            let w = m.weight ?? mealWeight(for: m.mealType)
            if !(w > 0) { continue }
            sumV += veg * w
            sumC += carb * w
            sumP += prot * w
            wSum += w
            count += 1
        }

        if count == 0 || wSum <= 0 { return nil }
        let ratio = PlateRatio(
            veg: r1(sumV / wSum),
            carb: r1(sumC / wSum),
            protein: r1(sumP / wSum)
        )
        let score = scoreRatio(ratio, profile: prof.id)
        let delta = PlateRatio(
            veg: r1(ratio.veg - t.veg),
            carb: r1(ratio.carb - t.carb),
            protein: r1(ratio.protein - t.protein)
        )

        return DailyBalanceResult(
            ratio: ratio,
            score: score,
            profile: prof.id,
            target: t,
            mealCount: count,
            totalWeight: r2(wSum),
            delta: delta,
            nextMeal: nextMealTip(ratio: ratio, profile: prof.id)
        )
    }

    static func formatCaregiverSummary(
        dateText: String = "วันนี้",
        balance: DailyBalanceResult?,
        mainCount: Int = 0,
        snackCount: Int = 0,
        profile: ProfileId = defaultProfile
    ) -> String {
        guard let balance else { return "" }
        let prof = getProfile(profile)
        let t = prof.target
        let r = balance.ratio
        let countLine = snackCount > 0
            ? "บันทึกแล้ว: มื้อหลัก \(mainCount) มื้อ · ของว่าง \(snackCount) มื้อ (ถ่วงน้ำหนัก \(balance.totalWeight))"
            : "บันทึกแล้ว: \(balance.mealCount) มื้อ"
        let lines = [
            "สรุปสัดส่วนอาหาร KinWhy AI (\(dateText))",
            "โปรไฟล์: \(prof.code) (\(prof.labelTh))",
            countLine,
            "ความใกล้เคียงเป้า \(prof.code) ทั้งวัน: \(balance.score)% (\(scoreWord(balance.score)))",
            "• ผัก \(Int(r.veg.rounded()))% (เป้า \(formatPct(t.veg))%)",
            "• ข้าว-แป้ง \(Int(r.carb.rounded()))% (เป้า \(formatPct(t.carb))%)",
            "• โปรตีน \(Int(r.protein.rounded()))% (เป้า \(formatPct(t.protein))%)",
            "แนะนำมื้อถัดไป: \(balance.nextMeal)",
            "หมายเหตุ: ประเมินจากพื้นที่ภาพบนจาน ไม่ใช่การชั่งน้ำหนักกรัม"
        ]
        return lines.joined(separator: "\n")
    }

    static func detectedItems(from classAreas: [String: Double]) -> [DetectedItem] {
        classAreas
            .filter { $0.key != "background" && $0.value > 0.002 }
            .sorted { $0.value > $1.value }
            .map { key, val in
                DetectedItem(
                    name: classNamesTh[key] ?? key,
                    pct: ((val * 1000.0).rounded()) / 10.0
                )
            }
    }

    static func formatPct(_ value: Double) -> String {
        if value.truncatingRemainder(dividingBy: 1) == 0 {
            return String(Int(value))
        }
        return String(format: "%.1f", value)
    }

    struct WearableOverviewPayload: Codable, Equatable {
        let veg: Int
        let carb: Int
        let protein: Int
        let dateFrom: String
        let dateTo: String
    }

    private static let bangkokCalendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Bangkok") ?? TimeZone(secondsFromGMT: 7 * 3600)!
        return cal
    }()

    static func thaiDateKey(_ date: Date) -> String {
        let comps = bangkokCalendar.dateComponents([.year, .month, .day], from: date)
        let y = comps.year ?? 2026
        let m = comps.month ?? 1
        let d = comps.day ?? 1
        return String(format: "%04d-%02d-%02d", y, m, d)
    }

    static func wearableOverview(
        meals: [StoredMeal],
        profile: ProfileId = defaultProfile,
        from: Date = Date(),
        to: Date? = nil
    ) -> WearableOverviewPayload {
        let endDate = to ?? from
        let k1 = thaiDateKey(from)
        let k2 = thaiDateKey(endDate)
        let dateFrom = min(k1, k2)
        let dateTo = max(k1, k2)

        let filtered = meals.filter { m in
            guard m.status == .done && m.isFood else { return false }
            let dk = thaiDateKey(m.createdAt)
            return dk >= dateFrom && dk <= dateTo
        }

        guard let bal = dailyBalance(
            meals: filtered.map { DailyMealInput(ratio: $0.ratio, weight: $0.mealWeight, mealType: $0.mealType) },
            profile: profile
        ) else {
            return WearableOverviewPayload(veg: 0, carb: 0, protein: 0, dateFrom: dateFrom, dateTo: dateTo)
        }

        let vals = [bal.ratio.veg, bal.ratio.carb, bal.ratio.protein]
        var floors = vals.map { Int(floor($0)) }
        let rem = max(0, 100 - (floors[0] + floors[1] + floors[2]))
        let order = [0, 1, 2].sorted { (vals[$0] - Double(floors[$0])) > (vals[$1] - Double(floors[$1])) }
        for i in 0..<rem {
            floors[order[i % 3]] += 1
        }
        return WearableOverviewPayload(
            veg: floors[0],
            carb: floors[1],
            protein: floors[2],
            dateFrom: dateFrom,
            dateTo: dateTo
        )
    }
}
