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
    func test_prismaticFlow_fieldMaskAndVignette() {
        let spec = SkinThemeID.prismaticFlow.backdropSpec
        XCTAssertEqual(spec.fieldMask?.inner ?? 0, 0.40, "官方 field 遮罩黑区起点 40%")
        XCTAssertEqual(spec.vignette?.count ?? 0, 5, "官方暗角五段色标")
        let inField = spec.blobs.filter(\.inField).count
        XCTAssertEqual(inField, 2, "青/珊瑚光斑归入 field（环境光晕在外）")
    }

    /// 光斑缩放官方语义：有起点（cyan .92→1.17 / coral 1.1→.84）、透明度恒定。
    func test_prismaticFlow_blobOfficialScale() {
        let blobs = SkinThemeID.prismaticFlow.backdropSpec.blobs
        let cyan = blobs[2], coral = blobs[3]
        XCTAssertEqual(cyan.fromScale, 0.92)
        XCTAssertEqual(cyan.toScale, 1.17)
        XCTAssertEqual(coral.fromScale, 1.1)
        XCTAssertEqual(coral.toScale, 0.84)
        XCTAssertEqual(cyan.opacityRange.lowerBound, cyan.opacityRange.upperBound,
                       "官方 cyan 透明度恒定 0.9")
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
        XCTAssertEqual(field.durationRange.lowerBound, 8, "官方单星周期下限 8s")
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
