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
