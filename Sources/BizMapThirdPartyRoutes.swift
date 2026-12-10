import Foundation

struct BizMapStep {
    let name: String
    let icon: String
    let service: String
    let entry: String
    let detail: String
    let result: String?
    let asyncInput: Bool
    let inputLabel: String?
    let destinationScene: String?

    init(_ name: String, _ icon: String, _ service: String, _ entry: String, _ detail: String,
         result: String? = nil, asyncInput: Bool = false, inputLabel: String? = nil, destinationScene: String? = nil) {
        self.name = name
        self.icon = icon
        self.service = service
        self.entry = entry
        self.detail = detail
        self.result = result
        self.asyncInput = asyncInput
        self.inputLabel = inputLabel
        self.destinationScene = destinationScene
    }
}

struct BizMapRoute: Identifiable {
    var id: String { name }
    let name: String
    let steps: [BizMapStep]
    var boundary: String? = nil

    func matches(_ keyword: String) -> Bool {
        name.localizedCaseInsensitiveContains(keyword) || steps.contains { step in
            [step.name, step.service, step.entry].contains { $0.localizedCaseInsensitiveContains(keyword) }
        }
    }
}

extension BizMapRoute {
    static func forScene(_ scene: String) -> [Self] {
        switch scene {
        case "自有阵地": return ownTraffic
        case "外部预约": return appointmentTraffic
        case "外部下单核销": return redemptionTraffic
        case "安装与零售入口": return retailTraffic
        case "注册与会员卡": return membership
        case "成长与积分": return growthAndPoints
        case "车辆与档案": return vehicleArchive
        case "服务记录与评价": return serviceRecords
        case "商品导购": return productGuide
        case "门店服务": return storeServices
        case "上门与救援": return roadsideServices
        case "卡券与权益": return cardEntitlements
        case "交易活动": return tradePromotions
        case "企微与车主 CRM": return crmAndWeCom
        case "评价与口碑": return reputation
        case "消息与门店运营": return messagingAndOperations
        case "搜索增长": return searchGrowth
        case "基础数据": return referenceData
        case "开放平台与数据": return gatewayAndData
        case "车主研发工作台": return engineeringWorkbench
        case "AI 车管家": return carAssistant
        case "链路与质量": return aiTraceAndQuality
        case BizMapDomain.threeChannel: return redemption
        case "淘内安装": return installation
        case "实物履约": return retail
        case "企业客户": return enterprise
        default: return []
        }
    }

    private static let routeCoupon = BizMapStep("识别渠道", "arrow.triangle.branch", "ultra", "ThirdUnifyFacade.routeCode",
        "接收券码和门店 ID，识别渠道并返回路由结果。联调代码指向 storesaas，具体界面动作待核实。")
    private static let verifyCoupon = BizMapStep("查券验券", "ticket", "ultra", "ThirdUnifyFacade.queryCodeContent",
        "按已选渠道委派对应 Flow。执行核销时使用验券流水号 voucherSerial。")
    private static let createOrderTail: [BizMapStep] = [
        .init("交接创单", "tray.and.arrow.down", "RocketMQ → ultra", "THIRD_CANAL_ASYNC_CREATE_ORDER",
              "核销成功后投递消息。消费者按验券流水做幂等检查、准备创单参数。投递失败会告警，核销仍可返回成功。", asyncInput: true),
        .init("养车落单", "doc.badge.plus", "b2ctradecenter", "TcTradeOrderFacade.createOrder",
              "交易中心同步写入订单、启动订单状态机，返回 orderNo 和 orderId。"),
        .init("回填单号", "checkmark.circle", "ultra", "ThirdCanalCreateOrderService.finishCreateOrder",
              "发送创单成功通知并回填验券流水。用 voucherSerial 找到 orderNo 后可查询实际订单。成功通知的下游消费待核实。", result: "订单可查"),
    ]

    private static let redemption: [Self] = [
        .init(name: "高德", steps: [routeCoupon, verifyCoupon,
            .init("执行核销", "checkmark.seal", "ultra → 高德", "GaodeThirdUnifyFlow.writeOff",
                  "用验券流水取券和门店，调用高德 V2 核销接口。成功后标记流水已核销。", result: "券已核销"),
        ] + createOrderTail, boundary: "上游界面动作待核实 · 点步骤查看接口和结果"),
        .init(name: "美团／抖音／快手", steps: [routeCoupon, verifyCoupon,
            .init("渠道核销", "checkmark.seal", "ultra → 渠道", "MeituanThirdUnifyFlow / DouyinThirdUnifyFlow / KuaishouThirdUnifyFlow",
                  "各 Flow 调自己的平台核销接口，成功后更新验券流水。三者进入同一个创单消息分支。", result: "券已核销"),
        ] + createOrderTail),
        .init(name: "车点点", steps: [routeCoupon, verifyCoupon,
            .init("车点点核销", "checkmark.seal", "ultra → 车点点", "CddThirdUnifyFlow.writeOff",
                  "车点点同样走核销后异步创单。部分流水已在验券阶段取得预生成单号，消费时还要检查实际创单状态。", result: "核销返回成功"),
        ] + createOrderTail),
        .init(name: "闪购／轻店／企客", steps: [routeCoupon, verifyCoupon,
            .init("核销已有服务", "checkmark.seal", "ultra → scfservice", "ThirdVerifyOrderHelper.verifyOrderToFulfil / TMQDThirdUnifyFlow.unifiedWriteOff",
                  "闪购和企客凭券查既有履约服务单，调用统一核销。轻店有专用门店和车牌校验，再调用统一核销。"),
            .init("查履约与流水", "checkmark.circle", "scfservice · ultra", "ServiceOrderFacade.verifyOrderUnified",
                  "按券码核对服务单核销结果，按 voucherSerial 查本次核销流水。轻店还会同步淘宝行业风控结果。", result: "已有服务单核销"),
        ]),
        .init(name: "门店入驻", steps: [
            .init("办理入驻申请", "storefront", "ultra", "ChannelOnboardingFacade.handle",
                  "办理完成时，先校验门店映射及涉及的缴费规则。申请审核通过后，按申请单触发同步。"),
            .init("同步渠道绑定", "link", "ultra", "OnboardingSyncJob.syncApplication",
                  "领取该申请的同步任务并绑定渠道门店。美团可带团单绑定，高德普通申请再次校验缴费。"),
            .init("回写入驻状态", "checkmark.circle", "ultra", "OnboardingSyncJob.complete / fail",
                  "绑定成功后更新申请和办事记录，门店来源的申请还记录签约。同步失败保留状态，可按单重试。", result: "入驻状态可查"),
        ]),
    ]

    private static let installation: [Self] = [
        .init(name: "安装工单入单", steps: [
            .init("定时拉安装工单", "clock", "ttrade", "NewLoadTmallInstallServiceProviderOrderJob",
                  "ttrade 定时调用安装工单拉取集成。天猫侧具体界面动作待核实。"),
            .init("查询天猫工单", "doc.text.magnifyingglass", "extgateway → 天猫", "NewTmallServiceOrderBizServiceImpl.newLoadTmallServiceOrder",
                  "按查询条件调用天猫工单接口。拉到工单后转换成消息并发到 EXTGATEWAY_SALE。"),
            .init("接收并落单", "doc.badge.plus", "ttrade", "NewTmallNewInstallServiceEventListener",
                  "消费工单消息，按消息操作处理建单、更新和完成。建单成功会发送交易提交成功消息。", result: "交易单可查", asyncInput: true),
        ]),
        .init(name: "SP 服务单入单", steps: [
            .init("定时拉服务单", "clock", "ttrade", "LoadTmallSpServiceOrderJob.execute",
                  "按时间窗口请求天猫服务商服务单，调用 tradeextgateway 的拉单接口。"),
            .init("取单并发消息", "tray.and.arrow.down", "tradeextgateway → 天猫", "LoadTmallSpServiceOrdersTask",
                  "查询天猫 SP 服务单，发送 EXTGATEWAY_SALE_TAOBAO_SP_SERVICE_ORDER 消息。"),
            .init("消费服务单消息", "doc.badge.plus", "ttrade", "TmallSpServiceOrderEventListener",
                  "消费 SP 服务单消息，提交交易单。成功时发布交易提交成功消息。", result: "交易单可查", asyncInput: true),
        ]),
        .init(name: "安装服务核销", steps: [
            .init("接收核销请求", "ticket", "scfservice", "TmallInstallVerifyOrderCmdServiceImpl.verifyOrder",
                  "按 serviceId 读安装服务单，校验待核销状态、门店映射、服务明细和数量。"),
            .init("创建核销批次", "square.stack", "scfservice", "TmallInstallVerifyOrderCmdServiceImpl.creatVerifyBatch",
                  "生成批次，按天猫工单号和核销序号组装本次与累计核销量。"),
            .init("调用天猫核销", "arrow.up.right", "extgateway → 天猫", "SyncTmallServiceVerifyFacade",
                  "scfservice 通过 NewTmallServiceAdapter 调用天猫工单核销；核销序号作为平台幂等依据。"),
            .init("更新核销批次", "checkmark.circle", "scfservice", "TmallInstallVerifyOrderCmdServiceImpl.updateVerifyBatch",
                  "天猫调用成功后更新本地核销批次并返回 verifyBatchNo。可用天猫工单号和本地批次交叉核对。", result: "核销结果可核对"),
        ]),
    ]

    private static let retail: [Self] = [
        .init(name: "天猫官旗", steps: [
            .init("定时拉订单", "clock", "ttrade", "LoadTaobaolOrderJob.process",
                  "拉取任务按时间区间请求淘宝订单，网关也支持按平台单号拉取。"),
            .init("取单发消息", "tray.and.arrow.down", "extgateway → 淘宝", "TaobaoOrderLoadServiceImpl",
                  "调用淘宝查询订单，转换为 EXTGATEWAY_SALE 淘宝订单消息。"),
            .init("接收平台单", "doc.badge.plus", "ttrade", "NewTBOrdersEventListener",
                  "接收淘宝订单消息，解析并提交交易订单。", result: "订单可追踪", asyncInput: true),
            .init("上报发货", "shippingbox", "scfcoord → 网关", "TmallWholeOrderLogisticsExt / TmallShopWholeOrderLogisticsExt",
                  "收到物流同步记录后，按履约场景调用淘宝或天猫供销物流接口。按平台订单号、包裹号和响应核对回传。", result: "平台物流响应", inputLabel: "发货阶段"),
        ]),
        .init(name: "抖店", steps: [
            .init("接通知或定时拉单", "clock", "ttrade", "DoudianPullOrderNotifyEventListener / LoadDoudianOfficialStoreOrderJob",
                  "订单通知触发定向拉取；另有官店定时拉单任务。"),
            .init("调用抖店取单", "tray.and.arrow.down", "tradeextgateway → 抖店", "PullDoudianOrderFacadeImpl",
                  "网关支持按单号或时间查询平台订单。"),
            .init("接收订单消息", "doc.badge.plus", "ttrade", "DoudianOrderEventListener.doConsume",
                  "消费拉回的订单消息，进入抖店交易订单处理。", result: "订单可追踪", asyncInput: true),
            .init("整单或分包发货", "shippingbox", "scfcoord → 抖店", "DoudianAdapterImpl.wholePackDelivery / multiPackDelivery",
                  "收到物流同步记录后，根据策略选择整单或多包裹接口。使用平台订单号和包裹响应核对回传结果。", result: "平台物流响应", inputLabel: "发货阶段"),
        ]),
        .init(name: "库存推送", steps: [
            .init("进入库存同步", "cube", "saleinventory", "PushTmallFlagInventoryExtPt.execute / SyncInventoryDouDian.doudianSyncInventory",
                  "天猫旗店走库存推送扩展；抖店有库存同步任务。"),
            .init("按渠道更新库存", "arrow.up.right", "天猫／抖店", "PushTmallFlagInventoryExtPt / SyncInventoryDouDian.startSync",
                  "按渠道商品映射推送库存。抖店调用 SKU 库存同步接口。", result: "渠道库存响应"),
        ]),
        .init(name: "天猫商品改价", steps: [
            .init("处理改价同步", "tag", "ic", "ShopItemInfoSyncForTmallStrategy.doSync",
                  "按店铺、商品和新售价调用天猫改价接口。上游操作入口待核实。"),
            .init("记录改价结果", "checkmark.circle", "ic · 天猫", "TmallManagerService.updateItemPrice",
                  "调用平台改价后更新本地商品售价，随后返回平台成功状态或错误。平台是否改价成功以响应为准。", result: "平台改价响应"),
        ]),
    ]

    private static let enterprise: [Self] = [
        .init(name: "企客 API", steps: [
            .init("接收企业订单", "building.2", "ultra", "DkOrderOpenGatewayFacade.submitOrder",
                  "开放网关订单接口接收企业下单请求，进入企客 API 订单处理。"),
            .init("校验并准备创单", "checklist", "ultra", "DkOrderOpenGatewayService.submitOrder",
                  "核对企业及签约商品，按单品或组合商品走对应创单逻辑。"),
            .init("创养车订单", "doc.badge.plus", "b2ctradecenter", "TcOrderService → TcTradeOrderFacade.createOrder",
                  "提交养车订单。ultra 记录企业订单与养车订单关联，并返回养车订单标识。", result: "返回养车单号"),
            .init("凭券核销", "checkmark.circle", "ultra → scfservice", "DkhThirdUnifyFlow.writeOff",
                  "在统一到店核销路径，企客券关联已有履约服务单。核销结果可按服务单及验券流水核对。", result: "履约结果可查", inputLabel: "到店阶段"),
        ]),
        .init(name: "企客请购", steps: [
            .init("提交并审核请购", "doc.text", "ultra", "DkQgOrderFacade.createQgOrder / reviewQgOrder",
                  "保存请购单及明细；审核通过转待付款，拒绝则关单。"),
            .init("记录支付成功", "creditcard", "ultra", "QgOrderService.updateQgOrderToSuccess",
                  "保存支付流水，更新请购单为支付成功，投递请购支付成功消息。"),
            .init("生成兑换码", "ticket", "ultra", "QgOrderPaySuccessHandler → QgOrderService.handleQgOrderAfterPay",
                  "消费支付成功消息生成兑换码，并按企业资料处理通知。", asyncInput: true),
            .init("兑换并创单", "doc.badge.plus", "ultra → b2ctradecenter", "DkOrderFacade.exchangeOrder",
                  "验证兑换码与签约商品，调用交易创单，成功后回填订单并消费兑换码。", result: "兑换订单可查"),
            .init("凭券核销", "checkmark.circle", "ultra → scfservice", "DkhThirdUnifyFlow.writeOff",
                  "在统一到店核销路径，企客请购券和企客 API 券共用企客履约核销处理。", result: "履约结果可查", inputLabel: "到店阶段"),
        ]),
    ]
}
