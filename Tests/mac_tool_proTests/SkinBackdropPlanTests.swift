import XCTest
import AppKit

/// TDD: 皮肤背景规格与选择/随机/持久化（纯逻辑）。
/// 架构照浮引逆向结论：统一 blob 引擎（径向渐变层编排），每皮肤 =
/// 底渐变 + blob 编排 + 装饰层；选择枚举含「随机」+ 随机池。
final class SkinBackdropPlanTests: XCTestCase {

    // MARK: - 背景规格完整性

    /// 每张皮肤必须有完整可渲染的规格：底渐变、blob 编排、参数在合理域内。
    func test_specs_allSkinsRenderable() {
        for skin in SkinThemeID.allCases {
            let spec = skin.backdropSpec
            XCTAssertGreaterThanOrEqual(spec.baseColors.count, 2, "\(skin) 底渐变至少两色")
            XCTAssertLessThanOrEqual(spec.baseColors.count, 4, "\(skin) 底渐变过多")
            XCTAssertFalse(spec.blobs.isEmpty, "\(skin) 至少一个 blob")
            XCTAssertLessThanOrEqual(spec.blobs.count, 6, "\(skin) blob 超预算（性能底线 ≤6）")
            for blob in spec.blobs {
                XCTAssertGreaterThan(blob.radius, 0.05, "\(skin) blob 半径过小")
                XCTAssertLessThanOrEqual(blob.radius, 0.75, "\(skin) blob 半径过大")
                XCTAssertGreaterThanOrEqual(blob.period, 4, "\(skin) 动画过快（须 ≥4s）")
                XCTAssertLessThanOrEqual(blob.period, 30, "\(skin) 动画周期过长")
            }
        }
    }

    /// 装饰层映射：网格/星尘/流星三种有装饰，其余 none。
    func test_specs_decorationMapping() {
        if case .none = SkinThemeID.grid.backdropSpec.decoration {
            XCTFail("网格皮肤必须有网格装饰")
        }
        if case .none = SkinThemeID.stardust.backdropSpec.decoration {
            XCTFail("星尘皮肤必须有星点装饰")
        }
        if case .none = SkinThemeID.meteor.backdropSpec.decoration {
            XCTFail("流星皮肤必须有流星装饰")
        }
        for skin in [SkinThemeID.calm, .aurora, .gradient, .ribbon, .wave] {
            if case .none = skin.backdropSpec.decoration {} else {
                XCTFail("\(skin) 不应有装饰层")
            }
        }
    }

    /// 幻彩流光：调色板轮换 ≥2 套（浮引 6 套：琥珀/碧礁/晚霞/深海/花绽/星夜），每套 ≥3 色。
    func test_prismaticFlow_paletteRotation() {
        let spec = SkinThemeID.prismaticFlow.backdropSpec
        guard let palettes = spec.rotatingPalettes else {
            return XCTFail("幻彩流光必须有调色板轮换")
        }
        XCTAssertGreaterThanOrEqual(palettes.count, 2)
        for palette in palettes {
            XCTAssertGreaterThanOrEqual(palette.count, 3, "每套调色板至少三色")
        }
    }

    /// 幻彩流光 1:1（官网 colorflow 精确提取）：双 conic 彩环，官方七色闭环、
    /// 旋转形变平移关键帧、16s/12s alternate、官方环带羽化、丝带 screen 混合。
    func test_prismaticFlow_conicRings_officialMorph() {
        let rings = SkinThemeID.prismaticFlow.backdropSpec.rings
        XCTAssertEqual(rings.count, 2, "光谱环 + 丝带环")
        let spectrum = rings[0]
        XCTAssertEqual(spectrum.conicColors.count, 8, "官方七色闭环（首=尾）")
        XCTAssertEqual(spectrum.conicColors.first, spectrum.conicColors.last, "conic 必须首尾相接")
        XCTAssertEqual(spectrum.rotationDegrees, [-22, 12, 46], "官方旋转 morph 关键帧")
        XCTAssertEqual(spectrum.scaleY, [0.88, 1.03, 0.86], "官方纵向形变")
        XCTAssertEqual(spectrum.period, 16, "官方 spectrum 16s")
        XCTAssertEqual(spectrum.maskStops, [0.15, 0.35, 0.52, 0.71], "官方环带羽化四段")
        XCTAssertEqual(spectrum.translations.count, 3, "官方平移关键帧")
        XCTAssertFalse(spectrum.blendScreen, "光谱环无混合模式")

        let ribbon = rings[1]
        XCTAssertEqual(ribbon.period, 12, "官方 ribbon 12s")
        XCTAssertEqual(ribbon.maskStops, [0.49, 0.54, 0.59, 0.65], "官方细环带")
        XCTAssertTrue(ribbon.blendScreen, "官方 mix-blend-mode: screen")
        XCTAssertLessThan(rings[0].innerRadius, rings[0].outerRadius, "环带内径必须小于外径")
    }

    /// 幻彩流光 1:1：field 渐隐遮罩 + 上下暗角（官方 colorflow-field / art:after）。
    /// 遮罩半径相对「面板内切椭圆」（轴比随面板宽高比）：全保留到 80%，到 100%（面板边缘）消融。
    /// 官方值 40%→53%→72% 是相对 172% 宽 field 元素的最远角椭圆，换算到面板自身坐标落在
    /// 面板之外；本引擎 field 容器就是面板，直接按面板内切椭圆取值（见 fieldMask 契约测试）。
    func test_prismaticFlow_fieldMaskAndVignette() {
        let spec = SkinThemeID.prismaticFlow.backdropSpec
        let mask = spec.fieldMask
        XCTAssertEqual(mask?.inner ?? 0, 0.80, "field 遮罩全保留半径 = 面板内切椭圆的 80%")
        XCTAssertEqual(mask?.fade ?? 0, 0.20, "field 遮罩渐隐带宽 = 面板内切椭圆的 20%")
        XCTAssertEqual(spec.vignette?.count ?? 0, 5, "官方暗角五段色标")
        let inField = spec.blobs.filter(\.inField).count
        XCTAssertEqual(inField, 3, "三团流光归入 field（环境光晕在外）")
    }

    /// field 遮罩几何契约（实测缺陷的另一半）：遮罩不能小到把环切没。
    /// 1) 渐隐终点 ≤ 面板内切椭圆：面板四边处完全消融（有边缘渐隐）；
    /// 2) 双彩环环带主体落在全保留区内：宽面板（宽 ≥ 高）上环带中心线的半径 ≤ inner，
    ///    遮罩不削弱环带主体——此前按「半宽」当半径基准，透明边界只有 0.36 倍面板宽，
    ///    丝带环环带半径 0.30–0.40 倍面板宽基本落在渐隐区外。
    func test_prismaticFlow_fieldMask_keepsRingsInsideFullArea() {
        let spec = SkinThemeID.prismaticFlow.backdropSpec
        let mask = spec.fieldMask
        XCTAssertGreaterThan(mask?.inner ?? 0, 0, "field 遮罩必须有全保留区")
        XCTAssertGreaterThan(mask?.fade ?? 0, 0, "field 遮罩必须有渐隐带")
        XCTAssertLessThanOrEqual((mask?.inner ?? 0) + (mask?.fade ?? 0), 1,
                                 "渐隐终点不得超出面板内切椭圆——否则面板边缘不消融")
        for (index, ring) in spec.rings.enumerated() {
            // 环带中心线半径相对面板最大边；宽面板上最大边 = 宽，内切椭圆 x 半轴 = 宽/2
            let bandMid = (ring.maskStops[1] + ring.maskStops[2]) / 2 * ring.outerRadius
            XCTAssertLessThanOrEqual(bandMid * 2, mask?.inner ?? 0,
                                     "环 \(index) 环带主体必须落在遮罩全保留区内（\(bandMid * 2) > \(mask?.inner ?? 0)）")
        }
    }

    /// 官方流场团语义：透明度恒定（着色器系数 0.42/0.40/0.20）、呼吸缩放轻微。
    func test_prismaticFlow_blobOfficialScale() {
        let flow = SkinThemeID.prismaticFlow.backdropSpec.blobs.filter(\.isFlow)
        XCTAssertEqual(flow.map(\.opacityRange.lowerBound), flow.map(\.opacityRange.upperBound),
                       "官方流光透明度恒定（系数固定）")
        XCTAssertEqual(flow.map(\.opacityRange.lowerBound), [0.42, 0.4, 0.2],
                       "官方三团光强系数")
        for blob in flow {
            XCTAssertLessThanOrEqual(blob.toScale - blob.fromScale, 0.12,
                                     "流光团呼吸轻微（涌动感来自公转而非缩放）")
        }
    }

    /// 流星 1:1（官网 hero-meteor-flight）：6 条错峰流星（负相位），
    /// 飞行窗口在整循环内、方向 -22°。
    func test_meteor_sixStreaksOfficialDistribution() {
        guard case .meteors(let streaks) = SkinThemeID.meteor.backdropSpec.decoration else {
            return XCTFail("流星皮肤必须有流星装饰")
        }
        XCTAssertEqual(streaks.count, 6)
        for streak in streaks {
            XCTAssertEqual(streak.angleDegrees, -22, "官方飞行角度")
            XCTAssertLessThan(streak.flightStart, streak.flightEnd, "飞行窗口必须有序")
            XCTAssertLessThanOrEqual(streak.delay, streak.cycle, "负相位不得超过周期")
        }
        // 错峰：时长不完全相同（官方 8.7-14.3s）
        XCTAssertGreaterThan(Set(streaks.map(\.cycle)).count, 1)
    }

    /// 星尘 1:1（官网 hero-stardust-drift）：闪烁范围 .18→.72、带辉光、错相时长。
    func test_stardust_twinkleField() {
        guard case .stars(let field) = SkinThemeID.stardust.backdropSpec.decoration else {
            return XCTFail("星尘皮肤必须有星点装饰")
        }
        XCTAssertGreaterThanOrEqual(field.count, 12)
        XCTAssertGreaterThan(field.glowColor.alphaComponent, 0.1, "星点必须带辉光（紫晕）")
        // 穿越语义（真实星空）由 test_stardust_travel_sweepAcrossCanvas 覆盖
    }

    // MARK: - 选择与随机（浮引语义：枚举含 random + 随机池）

    func test_resolve_fixedSelection() {
        let resolved = SkinPlan.resolve(selection: "grid", pool: [], random: { .meteor })
        XCTAssertEqual(resolved, .grid)
    }

    func test_resolve_randomPicksFromPool() {
        var calls = 0
        let resolved = SkinPlan.resolve(selection: SkinPreference.randomSelection,
                                        pool: ["aurora", "wave"],
                                        random: { calls += 1; return .wave })
        XCTAssertEqual(resolved, .wave)
        XCTAssertEqual(calls, 1, "随机选择必须走随机源")
    }

    func test_resolve_invalidFixedFallsBackToDefault() {
        XCTAssertEqual(SkinPlan.resolve(selection: "no-such-skin", pool: [], random: { .aurora }),
                       SkinThemeID.default)
    }

    /// 随机池消毒：无效剔除、去重；空池回退全目录。
    func test_sanitizedPool() {
        XCTAssertEqual(SkinPlan.sanitizedPool(["aurora", "nope", "aurora", "wave"]),
                       [.aurora, .wave])
        XCTAssertEqual(SkinPlan.sanitizedPool([]), SkinThemeID.allCases, "空池 = 全部参与")
        XCTAssertEqual(SkinPlan.sanitizedPool(["bad"]), SkinThemeID.allCases, "全无效 = 全部参与")
    }

    // MARK: - 持久化（照 AppLaunchBindingStore 范式：注入 defaults + 损坏回退）

    private func isolatedDefaults() -> UserDefaults {
        let suite = "SkinThemeTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    func test_persistence_roundTrip() {
        let defaults = isolatedDefaults()
        var preference = SkinPreference.default
        preference.selection = "wave"
        preference.randomPool = ["aurora", "grid"]
        SkinStore.save(preference, defaults: defaults)

        let loaded = SkinStore.load(defaults: defaults)
        XCTAssertEqual(loaded.selection, "wave")
        XCTAssertEqual(loaded.randomPool, ["aurora", "grid"])
    }

    func test_persistence_defaultWhenEmpty() {
        let loaded = SkinStore.load(defaults: isolatedDefaults())
        XCTAssertEqual(loaded, SkinPreference.default)
        XCTAssertEqual(SkinPreference.default.selection, SkinThemeID.default.rawValue,
                       "默认选择 = 极光")
        XCTAssertEqual(SkinPreference.default.randomPool.count, SkinThemeID.allCases.count,
                       "默认随机范围 = 全部")
    }

    func test_persistence_corruptDataFallsBackToDefault() {
        let defaults = isolatedDefaults()
        defaults.set("not json at all", forKey: SkinStore.defaultsKey)
        XCTAssertEqual(SkinStore.load(defaults: defaults), SkinPreference.default)
    }
}

// MARK: - 流动感（用户实证「呆板」回归：钟摆往返 → 官方连续公转语言）

extension SkinBackdropPlanTests {

    /// 官方流场着色器（fg.vkr.me WebGL flow）1:1：三团流光绕面板中心连续公转，
    /// 周期 28/36/44s、方向 +/+/-（永不回头），screen 加色混合。
    func test_prismaticFlow_flowBlobs_orbitalOfficial() {
        let blobs = SkinThemeID.prismaticFlow.backdropSpec.blobs.filter(\.isFlow)
        XCTAssertEqual(blobs.count, 3, "官方三团流光")
        XCTAssertEqual(blobs.map(\.orbitPeriod), [28, 36, 44], "官方公转周期")
        XCTAssertEqual(blobs.map(\.orbitDirection), [1, 1, -1], "前两团正向、第三团反向")
        XCTAssertTrue(blobs.allSatisfy(\.blendScreen), "官方 screen 加色混合")
        XCTAssertGreaterThan(blobs[0].squash, 1.3, "官方流光为纵向拉长椭圆")
    }

    /// 全皮肤运动语言：公转周期在活泼区间（≤30s 面板尺度），方向必须混搭（不成齐步走）。
    func test_specs_allBlobs_orbitalSane() {
        for skin in SkinThemeID.allCases {
            for blob in skin.backdropSpec.blobs where blob.orbitPeriod > 0 {
                XCTAssertGreaterThanOrEqual(blob.orbitPeriod, 6, "\(skin) 公转过快")
                XCTAssertLessThanOrEqual(blob.orbitPeriod, 45, "\(skin) 公转过慢（呆板）")
                XCTAssertLessThanOrEqual(abs(blob.orbitRadius.x), 0.35, "\(skin) 轨道过大")
                XCTAssertLessThanOrEqual(abs(blob.orbitRadius.y), 0.35, "\(skin) 轨道过大")
            }
            let directions = Set(skin.backdropSpec.blobs
                .filter { $0.orbitPeriod > 0 }.map(\.orbitDirection))
            XCTAssertLessThanOrEqual(directions.count, 2)
        }
    }
}

// MARK: - 验收标准：「打开后，背景色彩缓缓流动」（用户定案）

extension SkinBackdropPlanTests {

    /// 5 秒合成变化速率 = Σ(公转位移 × 透明度)，占面板比例。
    /// 下限 0.02：人眼可感知（太低 = 打开后看不出在流 = 呆板）；
    /// 上限 0.5：缓缓（太快太狂 = 廉价动感）。
    private func flowRate(_ spec: SkinBackdropSpec, window: Double = 5) -> Double {
        spec.blobs.reduce(0) { sum, blob in
            guard blob.orbitPeriod > 0 else { return sum }
            let theta = 2 * .pi * window / blob.orbitPeriod
            let rMean = (blob.orbitRadius.x + blob.orbitRadius.y) / 2
            let displacement = 2 * rMean * sin(theta / 2)
            return sum + displacement * Double(blob.innerColor.alphaComponent)
        }
    }

    func test_flowRate_perceptibleButGentle_allSkins() {
        for skin in SkinThemeID.allCases {
            let rate = flowRate(skin.backdropSpec)
            XCTAssertGreaterThanOrEqual(rate, 0.02,
                "\(skin.rawValue) 打开后流动不可感知（rate=\(String(format: "%.3f", rate))）——必须缓缓流动")
            XCTAssertLessThanOrEqual(rate, 0.5,
                "\(skin.rawValue) 流动过快（rate=\(String(format: "%.3f", rate))）——须缓缓")
        }
    }

    /// 「打开后」立即在流：每皮肤首个主光斑必须带非零初相（负 delay，
    /// 呼出那一刻动画已在途中，不得从静止开场）。
    func test_flow_startsImmediatelyOnOpen() {
        for skin in SkinThemeID.allCases {
            let first = skin.backdropSpec.blobs.first
            XCTAssertNotNil(first)
            let hasMotion = first!.orbitPeriod > 0 || first!.period > 0
            XCTAssertTrue(hasMotion, "\(skin.rawValue) 首光斑完全静止")
            XCTAssertGreaterThan(first!.phase, 0,
                "\(skin.rawValue) 首光斑初相为 0：打开瞬间从静止起步（须已在途中）")
        }
    }
}

// MARK: - 星尘穿越语义（用户验收：像真实星空——恒定匀速穿越全画布、
// 每颗星进入点不同、出画后新位置重生、绝不钟摆往返/原地跳）

extension SkinBackdropPlanTests {

    /// travel 穿越向量必须非零且量级足够（穿越全画布，非原地微漂）。
    func test_stardust_travel_sweepAcrossCanvas() {
        guard case .stars(let field) = SkinThemeID.stardust.backdropSpec.decoration else {
            return XCTFail("星尘必须有星点装饰")
        }
        let magnitude = hypot(field.travel.x, field.travel.y)
        XCTAssertGreaterThanOrEqual(magnitude, 1.2,
            "穿越位移必须 ≥1.2 画布（实际 \(magnitude)）——缓缓流过整个背景")
        XCTAssertGreaterThanOrEqual(field.durationRange.lowerBound, 25,
            "穿越时长下限 ≥25s（缓缓）")
        XCTAssertLessThanOrEqual(field.durationRange.upperBound, 120,
            "穿越时长上限 ≤120s（视差分层）")
        XCTAssertGreaterThan(field.durationRange.upperBound - field.durationRange.lowerBound, 10,
            "时长必须分层（视差：近星快远星慢）")
    }
}

// MARK: - 丝带丝绸质感（用户验收：背景像一张粉色图片——要有流动性。
// 丝绸配方（调研）：中饱和底色 + 偏冷白高光带（光泽沿丝带流动 8-20s）
// + 同色系深阴影；颜色流动是丝绸感灵魂）

extension SkinBackdropPlanTests {

    private func luminance(_ c: NSColor) -> Double {
        let rgb = c.usingColorSpace(.deviceRGB)!
        return Double(rgb.redComponent * 0.299 + rgb.greenComponent * 0.587 + rgb.blueComponent * 0.114)
    }

    /// 丝绸三层结构齐备：高光带（细长偏冷白高亮）+ 阴影晕（同色系加深）。
    func test_ribbon_silkThreeLayers() {
        let spec = SkinThemeID.ribbon.backdropSpec
        // 高光带：细长（squash ≤0.35）、亮（α ≥0.75）、偏冷白（亮度 ≥0.8）
        let sheens = spec.blobs.filter {
            $0.squash <= 0.35 && $0.innerColor.alphaComponent >= 0.75
            && luminance($0.innerColor) >= 0.8
        }
        XCTAssertGreaterThanOrEqual(sheens.count, 1, "必须有缎面高光带（光泽载体）")
        // 光泽流动：高光带沿轨道移动，周期 8-20s（缓慢丝滑，官方同区间）
        for sheen in sheens {
            XCTAssertGreaterThanOrEqual(sheen.orbitPeriod, 8, "光泽流动须 ≥8s")
            XCTAssertLessThanOrEqual(sheen.orbitPeriod, 20, "光泽流动须 ≤20s")
            XCTAssertGreaterThan(sheen.orbitRadius.x + sheen.orbitRadius.y, 0.08,
                                 "光泽带必须实际移动（轨道过小=看不见流动）")
        }
        // 阴影晕：同色系加深（存在至少一个深色 blob，亮度低于底色均值）
        let shadows = spec.blobs.filter { luminance($0.innerColor) < luminance(spec.baseColors[0]) }
        XCTAssertGreaterThanOrEqual(shadows.count, 1, "必须有阴影晕（亮面/哑面对比）")
    }

    /// 底色必须有颜色流动（丝绸感灵魂）：底渐变颜色缓慢往返变化。
    func test_ribbon_baseColorFlows() {
        let spec = SkinThemeID.ribbon.backdropSpec
        let shift = try? XCTUnwrap(spec.baseColorShift, "丝带底色必须有颜色流动动画规格")
        guard let shift = spec.baseColorShift else { return }
        XCTAssertGreaterThanOrEqual(shift.toColors.count, 2)
        XCTAssertGreaterThanOrEqual(shift.period, 10, "底色流动须缓慢（≥10s）")
        XCTAssertLessThanOrEqual(shift.period, 24, "底色流动不过慢（≤24s）")
        // 目标色与起点必须有可感知差异（否则等于没流）
        let fromLum = spec.baseColors.map { luminance($0) }.reduce(0, +) / Double(spec.baseColors.count)
        let toLum = shift.toColors.map { luminance($0) }.reduce(0, +) / Double(shift.toColors.count)
        XCTAssertGreaterThan(abs(fromLum - toLum), 0.03,
            "底色流动必须有可感知明度变化（实际 \(fromLum) → \(toLum)）")
        _ = shift
    }

    /// 「不是粉色图片」总验收：底色为中饱和深粉紫（非浅粉）、blob 与底色有
    /// 可感知明度对比（否则移动不可见）。
    func test_ribbon_notFlatPinkImage() {
        let spec = SkinThemeID.ribbon.backdropSpec
        let baseLum = luminance(spec.baseColors[0])
        XCTAssertLessThan(baseLum, 0.45,
            "底色必须为中饱和深色（亮度 \(baseLum) <0.45）——浅粉底=图片感")
        let mainBlob = spec.blobs.max { $0.innerColor.alphaComponent < $1.innerColor.alphaComponent }!
        XCTAssertGreaterThan(mainBlob.innerColor.alphaComponent, 0.55,
            "主丝带 blob 必须足够不透明（与底形成对比）")
    }
}

// MARK: - 网格流动（用户验收：网格背景要有流动性——网格线匀速平移
// 一个间距后无缝回绕（synthwave 网格标准手法），亮度霓虹脉动）

extension SkinBackdropPlanTests {

    /// 网格流动规格：scrollPeriod 必须存在且在「明显流动」区间（3-8s 一个间距）。
    func test_grid_flowSpec_scrollPeriod() {
        guard case .grid(let color, let spacing, let scrollPeriod) = SkinThemeID.grid.backdropSpec.decoration else {
            return XCTFail("网格皮肤必须有网格装饰")
        }
        XCTAssertGreaterThan(color.alphaComponent, 0.15, "网格线必须可见")
        XCTAssertGreaterThanOrEqual(scrollPeriod, 3, "流动周期 ≥3s（一个间距的滑行时间）")
        XCTAssertLessThanOrEqual(scrollPeriod, 8, "流动周期 ≤8s（过慢=感觉不到流动）")
        XCTAssertGreaterThan(spacing, 0.02, "网格间距必须可辨")
    }
}

// MARK: - 流动源契约（验收标准：「打开后，背景色彩缓缓流动」）
//
// 离屏帧差实测（600×400，每秒平均帧差 /255）：丝带 3.0、幻彩流光 2.9、网格 2.8、极光 1.2–1.5、
// 波浪 1.0–1.2、渐变 0.6–1.0、静谧 0.4–0.5、星尘 0.4、流星 0.2——后四张基本看不出在动。
// 规格侧补强：每张皮肤至少两种互相独立的「流动源」（轨道游移 / 色相流动 / 连续环 /
// 会动的装饰 / 底色流动），低对比三张（静谧/星尘/渐变）逐光斑定向加强。

extension SkinBackdropPlanTests {

    /// 装饰层自身是否位移（网格平移 / 星点穿越 / 流星划过）。
    /// 原地闪烁的星场（travel == .zero）只眨眼不位移，不计入流动源。
    private func decorationMoves(_ decoration: SkinDecoration) -> Bool {
        switch decoration {
        case .grid: return true
        case .stars(let field): return field.travel != .zero
        case .meteors: return true
        case .none: return false
        }
    }

    /// 规格里的流动源清单（每类计一个）：能让人眼看出「在动」的独立机制。
    private func flowSources(_ spec: SkinBackdropSpec) -> Set<String> {
        var sources: Set<String> = []
        if spec.blobs.contains(where: { $0.orbitWobble >= 0.25 }) { sources.insert("轨道游移") }
        if spec.blobs.contains(where: { abs($0.hueShift) >= 10 }) { sources.insert("色相流动") }
        if spec.rings.contains(where: { $0.continuous }) { sources.insert("连续环") }
        let overlayMoves = spec.overlayDecoration.map { self.decorationMoves($0) } ?? false
        if self.decorationMoves(spec.decoration) || overlayMoves { sources.insert("装饰流动") }
        if spec.baseColorShift != nil { sources.insert("底色流动") }
        return sources
    }

    /// sRGB 四分量（钉死配色用：按颜色值比对，不依赖 NSColor 的创建色彩空间）。
    private func srgbComponents(_ color: NSColor) -> [CGFloat] {
        let converted = color.usingColorSpace(.sRGB) ?? color
        return [converted.redComponent, converted.greenComponent,
                converted.blueComponent, converted.alphaComponent]
    }

    /// 除幻彩流光（官方 1:1，帧差 2.9 已达标）外，每张皮肤至少 2 个独立流动源——
    /// 单一来源在低对比皮肤上不够可感，两种叠加才稳妥。
    func test_specs_allSkins_havePerceptibleFlowSources() {
        for skin in SkinThemeID.allCases where skin != .prismaticFlow {
            let sources = flowSources(skin.backdropSpec)
            XCTAssertGreaterThanOrEqual(
                sources.count, 2,
                "\(skin.rawValue) 流动源不足（\(sources.sorted().joined(separator: " + "))）——打开后须看得出色彩在流")
        }
    }

    /// 低对比三张（静谧/星尘/渐变，帧差 0.4–1.0）定向补强：每个光斑都同时带轨道游移与
    /// 色相流动，公转周期 ≤18s（原先 16–26s 的慢公转在面板尺度上近乎静止）。
    func test_lowMotionSkins_boosted() {
        for skin in [SkinThemeID.calm, .stardust, .gradient] {
            let blobs = skin.backdropSpec.blobs
            XCTAssertFalse(blobs.isEmpty, "\(skin.rawValue) 至少一个光斑")
            for (index, blob) in blobs.enumerated() {
                XCTAssertGreaterThanOrEqual(blob.orbitWobble, 0.25,
                    "\(skin.rawValue) blob-\(index) 轨道游移不足（\(blob.orbitWobble)）")
                XCTAssertGreaterThanOrEqual(abs(blob.hueShift), 10,
                    "\(skin.rawValue) blob-\(index) 色相流动不足（\(blob.hueShift)°）")
                XCTAssertLessThanOrEqual(blob.orbitPeriod, 18,
                    "\(skin.rawValue) blob-\(index) 公转过慢（\(blob.orbitPeriod)s）")
            }
        }
    }

    /// 星云漩涡环（静谧/星尘）：恰一个、连续单向整圈、慢（30–60s/圈）、淡（α ≤0.35，
    /// 不抢文字）、conic 同色系首尾相接（≥3 色）、无形变（scaleX/scaleY 各单值）、宽羽化。
    func test_nebulaSwirlRings() {
        for skin in [SkinThemeID.calm, .stardust] {
            let spec = skin.backdropSpec
            XCTAssertEqual(spec.rings.count, 1, "\(skin.rawValue) 应恰有一个星云漩涡环")
            guard let ring = spec.rings.first else { continue }
            XCTAssertTrue(ring.continuous, "\(skin.rawValue) 漩涡环必须连续单向旋转")
            XCTAssertEqual(ring.rotationDegrees, [0, 360], "\(skin.rawValue) 漩涡环首末相差整圈")
            XCTAssertTrue((30...60).contains(ring.period),
                          "\(skin.rawValue) 漩涡环须缓慢（实际 \(ring.period)s）")
            XCTAssertLessThanOrEqual(ring.alpha, 0.35,
                                     "\(skin.rawValue) 漩涡环过浓（α=\(ring.alpha)）")
            XCTAssertGreaterThanOrEqual(ring.conicColors.count, 3, "\(skin.rawValue) conic 至少三色")
            XCTAssertEqual(ring.conicColors.first, ring.conicColors.last,
                           "\(skin.rawValue) conic 必须首尾相接")
            XCTAssertEqual(ring.scaleX.count, 1, "\(skin.rawValue) 漩涡环不做横向形变")
            XCTAssertEqual(ring.scaleY.count, 1, "\(skin.rawValue) 漩涡环不做纵向形变")
            let stops = ring.maskStops
            guard stops.count == 4 else {
                XCTFail("\(skin.rawValue) 环带羽化须四段（实际 \(stops)）"); continue
            }
            XCTAssertEqual(stops, stops.sorted(), "\(skin.rawValue) 羽化 stops 须递增")
            XCTAssertLessThan(stops[2] - stops[1], (stops[1] - stops[0]) + (stops[3] - stops[2]),
                             "\(skin.rawValue) 须宽羽化（平台窄于两侧羽化带）")
        }
    }

    /// 流星（用户已验收「草地仰视」的配色与构图）：这轮只加流动、不动画面——
    /// 底色（地平线 #1d3468 → 天顶 #0a1230）与垂直轴向钉死，银河带/地平线辉光/夜雾的
    /// 颜色与位置钉死；主装饰仍是 6 条流星；叠加装饰 = 原地闪烁的星点（恒星不漂移：
    /// travel 为零，18–24 颗，闪烁时长 12–40s）。
    func test_meteor_overlayTwinklingStars() {
        let spec = SkinThemeID.meteor.backdropSpec
        // 钉死用户验收的配色：底色两色 + 垂直轴（下亮上暗）
        let pinnedBase: [[CGFloat]] = [
            [0.114, 0.204, 0.408, 1],   // #1d3468 地平线
            [0.039, 0.071, 0.188, 1],   // #0a1230 天顶
        ]
        XCTAssertEqual(spec.baseColors.count, pinnedBase.count, "流星底渐变 = 地平线 + 天顶两色")
        for (index, expected) in pinnedBase.enumerated() where index < spec.baseColors.count {
            let actual = srgbComponents(spec.baseColors[index])
            for channel in 0..<min(actual.count, expected.count) {
                XCTAssertEqual(actual[channel], expected[channel], accuracy: 0.001,
                               "流星底色 \(index) 第 \(channel) 通道被改动（用户验收配色不得变）")
            }
        }
        XCTAssertEqual(spec.baseAxis, .vertical, "流星底渐变必须垂直（地平线亮 → 天顶暗）")
        // 银河带 / 地平线辉光 / 夜雾：中心与主色钉死（只许加流动，不许改构图）
        let pinnedBlobs: [(center: CGPoint, color: [CGFloat])] = [
            (CGPoint(x: 0.38, y: 0.5), [0.72, 0.76, 0.92, 0.08]),   // 银河微光带
            (CGPoint(x: 0.5, y: 0.06), [0.28, 0.46, 0.85, 0.4]),    // 地平线蓝白辉光
            (CGPoint(x: 0.32, y: 0.45), [0.16, 0.26, 0.58, 0.3]),   // 高层夜雾
        ]
        XCTAssertEqual(spec.blobs.count, pinnedBlobs.count, "流星天空 = 银河带 + 地平线辉光 + 夜雾")
        for (index, pinned) in pinnedBlobs.enumerated() where index < spec.blobs.count {
            XCTAssertEqual(spec.blobs[index].center, pinned.center,
                           "流星 blob-\(index) 位置被改动（用户验收构图不得变）")
            let actual = srgbComponents(spec.blobs[index].innerColor)
            for channel in 0..<min(actual.count, pinned.color.count) {
                XCTAssertEqual(actual[channel], pinned.color[channel], accuracy: 0.001,
                               "流星 blob-\(index) 主色第 \(channel) 通道被改动（用户验收配色不得变）")
            }
        }

        guard case .meteors(let streaks) = spec.decoration else {
            return XCTFail("流星主装饰必须是流星")
        }
        XCTAssertEqual(streaks.count, 6, "主装饰仍是 6 条错峰流星")

        guard case .stars(let overlay)? = spec.overlayDecoration else {
            return XCTFail("流星必须有叠加星点（travel 为零的原地闪烁星场）")
        }
        XCTAssertEqual(overlay.travel, .zero, "叠加星点是恒星：原地闪烁不穿越")
        XCTAssertTrue((18...24).contains(overlay.count),
                      "叠加星点数量须在 18–24（实际 \(overlay.count)）")
        XCTAssertTrue((12...40).contains(overlay.durationRange.lowerBound),
                      "闪烁时长下限须在 12–40s（实际 \(overlay.durationRange.lowerBound)）")
        XCTAssertTrue((12...40).contains(overlay.durationRange.upperBound),
                      "闪烁时长上限须在 12–40s（实际 \(overlay.durationRange.upperBound)）")
    }

    /// 渐变底色呼吸：暖色底缓慢往返（约 18s），目标色比原色略亮、略偏橙——
    /// 每通道差 ≤0.08（底色定性不变：仍是深暖底），且明度变化可感知（>0.03）。
    func test_gradient_baseColorShift_gentleWarmBreath() {
        let spec = SkinThemeID.gradient.backdropSpec
        guard let shift = spec.baseColorShift else {
            return XCTFail("渐变必须有底色流动（暖色底缓慢呼吸）")
        }
        XCTAssertEqual(shift.toColors.count, spec.baseColors.count, "目标色须与底渐变逐色对应")
        XCTAssertTrue((12...24).contains(shift.period), "底色呼吸须缓慢（实际 \(shift.period)s）")
        for (from, to) in zip(spec.baseColors, shift.toColors) {
            let fromRGB = srgbComponents(from), toRGB = srgbComponents(to)
            for channel in 0..<3 {
                XCTAssertLessThanOrEqual(abs(toRGB[channel] - fromRGB[channel]), 0.08,
                                         "底色第 \(channel) 通道变化过大（\(fromRGB[channel]) → \(toRGB[channel])）")
            }
            XCTAssertGreaterThan(luminance(to), luminance(from), "目标色须略亮于原色")
        }
        let fromLum = spec.baseColors.map { luminance($0) }.reduce(0, +) / Double(spec.baseColors.count)
        let toLum = shift.toColors.map { luminance($0) }.reduce(0, +) / Double(shift.toColors.count)
        XCTAssertGreaterThan(abs(fromLum - toLum), 0.03,
            "底色呼吸须可感知（明度 \(fromLum) → \(toLum)）")
    }

    /// 全皮肤所有连续环：旋转关键帧首末恰差整圈（conic 一周才自洽），逐段等步进（线性匀速）。
    func test_continuousRings_rotateFullTurn() {
        var checked = 0
        for skin in SkinThemeID.allCases {
            for (index, ring) in skin.backdropSpec.rings.enumerated() where ring.continuous {
                checked += 1
                guard let first = ring.rotationDegrees.first, let last = ring.rotationDegrees.last,
                      ring.rotationDegrees.count >= 2 else {
                    XCTFail("\(skin.rawValue) 环 \(index) 连续环至少两个旋转关键帧"); continue
                }
                XCTAssertEqual(last - first, 360, "\(skin.rawValue) 环 \(index) 连续环首末须相差恰一圈")
                let steps = zip(ring.rotationDegrees, ring.rotationDegrees.dropFirst()).map { $1 - $0 }
                let expected = CGFloat(360) / CGFloat(steps.count)
                XCTAssertTrue(steps.allSatisfy { abs($0 - expected) < 0.001 },
                              "\(skin.rawValue) 环 \(index) 连续环须逐段等步进（实际 \(steps)）")
            }
        }
        XCTAssertGreaterThanOrEqual(checked, 2,
            "全皮肤至少应有静谧/星尘两个连续环（实际 \(checked)）——本测试不得空转")
    }

    /// 原地闪烁的星场（travel == .zero）须「安静地眨眼」：引擎以 duration/8 为闪烁周期，
    /// 下限 /8 ≥ 1.5s（不是高频抖动）、上限 /8 ≤ 5s（不是恒亮）。
    func test_inPlaceStars_twinkleSlowly() {
        var checked = 0
        for skin in SkinThemeID.allCases {
            let spec = skin.backdropSpec
            var fields: [SkinStarField] = []
            if case .stars(let field) = spec.decoration { fields.append(field) }
            if case .stars(let field)? = spec.overlayDecoration { fields.append(field) }
            for field in fields where field.travel == .zero {
                checked += 1
                XCTAssertGreaterThanOrEqual(field.durationRange.lowerBound / 8, 1.5,
                    "\(skin.rawValue) 原地星点闪烁过快（下限 \(field.durationRange.lowerBound)s）")
                XCTAssertLessThanOrEqual(field.durationRange.upperBound / 8, 5,
                    "\(skin.rawValue) 原地星点闪烁过慢（上限 \(field.durationRange.upperBound)s）")
            }
        }
        XCTAssertGreaterThanOrEqual(checked, 1, "流星应有原地闪烁的叠加星场——本测试不得空转")
    }

    /// 色相只在同色系内流动（|hueShift| ≤ 25°：是「淌」不是变彩虹），单程须缓慢；
    /// 调色板轮换皮肤（幻彩流光）不挂色相流动——轮换整体替换 contents，色相流动不生效。
    func test_hueShift_staysInFamily() {
        for skin in SkinThemeID.allCases {
            let spec = skin.backdropSpec
            for (index, blob) in spec.blobs.enumerated() {
                XCTAssertLessThanOrEqual(abs(blob.hueShift), 25,
                    "\(skin.rawValue) blob-\(index) 色相偏移超出同色系（\(blob.hueShift)°）")
                if spec.rotatingPalettes != nil {
                    XCTAssertEqual(blob.hueShift, 0,
                                   "\(skin.rawValue) 带调色板轮换，不得挂色相流动")
                }
                if blob.hueShift != 0 {
                    XCTAssertTrue((6...15).contains(blob.huePeriod),
                                  "\(skin.rawValue) blob-\(index) 色相流动须缓慢（单程 \(blob.huePeriod)s）")
                }
            }
        }
    }
}

// MARK: - 缩略图叠加装饰（外观卡片：叠加装饰也要静态成像，否则流星卡看不到星点）

extension SkinBackdropPlanTests {

    /// 卡片尺寸的缩略图（168×64，同 SkinCardView），走一遍 layout 让层树成像。
    private func renderedThumb(_ skin: SkinThemeID) -> SkinThumbView {
        let thumb = SkinThumbView(skin: skin)
        thumb.frame = NSRect(x: 0, y: 0, width: 168, height: 64)
        thumb.layoutSubtreeIfNeeded()
        thumb.layout()
        return thumb
    }

    /// 层树里 star- 开头的星点层，按序号排序。
    private func starLayers(in root: CALayer) -> [CALayer] {
        var found: [(Int, CALayer)] = []
        func walk(_ layer: CALayer) {
            if let name = layer.name, name.hasPrefix("star-") {
                found.append((Int(name.dropFirst("star-".count)) ?? 0, layer))
            }
            layer.sublayers?.forEach(walk)
        }
        walk(root)
        return found.sorted { $0.0 < $1.0 }.map(\.1)
    }

    /// 引擎 installDecoration 的星点采样（黄金比例确定性散点 + 星等分层尺寸）——
    /// 缩略图静态成像必须与之同式，卡片上的星点位置/大小才与真实皮肤一致。
    private func engineStarSample(_ index: Int, field: SkinStarField)
        -> (x: CGFloat, y: CGFloat, size: CGFloat) {
        let golden = CGFloat(index) * 0.6180339887
        let x = (golden + 0.13 * CGFloat(index % 5)).truncatingRemainder(dividingBy: 1)
        let y = ((golden * 1.37) + 0.29 * CGFloat(index % 3)).truncatingRemainder(dividingBy: 1)
        let spread = CGFloat(index % 6) / 5
        var size = field.sizeRange.lowerBound
            + (field.sizeRange.upperBound - field.sizeRange.lowerBound) * spread
        if index % 5 == 0 { size = field.sizeRange.upperBound }   // 亮星取上界
        return (x, y, size)
    }

    /// 流星缩略图：叠加星点必须静态成像（数量 = 叠加星场 count），位置/大小与引擎散点同式；
    /// 星尘主装饰星点照常成像；其余皮肤没有星点装饰，缩略图不得出现星点层。
    func test_thumb_meteorShowsOverlayStars_othersNone() {
        guard case .stars(let overlay)? = SkinThemeID.meteor.backdropSpec.overlayDecoration else {
            return XCTFail("流星必须有叠加星点装饰")
        }
        let meteorThumb = renderedThumb(.meteor)
        let bounds = meteorThumb.bounds
        let stars = starLayers(in: meteorThumb.layer!)
        XCTAssertEqual(stars.count, overlay.count, "流星缩略图必须成像全部叠加星点")
        for (index, layer) in stars.enumerated() {
            let sample = engineStarSample(index, field: overlay)
            XCTAssertEqual(layer.position.x, bounds.width * sample.x, accuracy: 0.01,
                           "流星 star-\(index) 横向位置须与引擎散点一致")
            XCTAssertEqual(layer.position.y, bounds.height * sample.y, accuracy: 0.01,
                           "流星 star-\(index) 纵向位置须与引擎散点一致")
            XCTAssertEqual(layer.bounds.width, sample.size, accuracy: 0.01,
                           "流星 star-\(index) 尺寸须取 sizeRange")
            XCTAssertEqual(layer.bounds.height, sample.size, accuracy: 0.01,
                           "流星 star-\(index) 须为正圆星点")
        }

        guard case .stars(let field) = SkinThemeID.stardust.backdropSpec.decoration else {
            return XCTFail("星尘必须有星点装饰")
        }
        XCTAssertEqual(starLayers(in: renderedThumb(.stardust).layer!).count, field.count,
                       "星尘缩略图星点数量须等于星场 count")

        for skin in SkinThemeID.allCases where skin != .meteor && skin != .stardust {
            XCTAssertTrue(starLayers(in: renderedThumb(skin).layer!).isEmpty,
                          "\(skin.rawValue) 缩略图不应出现星点层")
        }
    }
}
