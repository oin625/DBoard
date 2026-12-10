extension BizMapRoute {
    static let ownTraffic: [Self] = [
        .init(name: "官方 App · 消息推送", steps: [
            .init("接收推送请求", "bell", "tesla", "UPushServiceImpl.sendPush",
                  "按目标用户、标签或平台选择推送方式。预约发送会先投递延时消息。"),
            .init("适配三端消息", "iphone", "tesla → 推送平台", "UPushServiceImpl.sendByAlias",
                  "按平台构建 iOS、Android 或 HarmonyOS 的消息内容。iOS 别名推送有单独的发送分支。", result: "发送结果可查"),
        ]),
        .init(name: "App 下单接口", steps: [
            .init("接收下单请求", "cart", "canary", "AppOrderFacadeImpl.submitOrder",
                  "获取登录用户并交给 AppOrderService。各客户端到接口的映射待核实。"),
            .init("转换并提交交易", "arrow.right.circle", "canary → 交易", "AppOrderService.submitOrderNew",
                  "转换下单参数并交给下单执行服务，成功后组装下单结果。", result: "返回下单结果"),
        ]),
        .init(name: "App 订单支付状态查询", steps: [
            .init("按订单号请求支付状态", "creditcard", "canary", "AppOrderFacadeImpl.getOrderPayStatus",
                  "从 App 的支付状态查询接口进入，支持传入以逗号分隔的订单号。"),
            .init("查询支付记录并判定", "checkmark.circle", "canary → 支付服务", "AppOrderService.getOrderPayStatus · AcquiescentTradePayFacadeService.listByOutTradeNo",
                  "按外部交易号取支付记录，命中 PAY_SUCCESS、PAY_FINISH 或 PAY_FROZEN 时返回 true。", result: "接口返回支付判定"),
        ]),
        .init(name: "微信小程序订单", steps: [
            .init("请求订单列表", "list.bullet", "canary", "AppOrderFacadeImpl.getWeiXinOrderList",
                  "设置微信订单查询渠道，缺少用户 ID 时从用户上下文获取。上游页面事件待核实。"),
            .init("返回订单列表", "doc.text", "canary", "WeiXinOrderBizService.getOrderList",
                  "查询并返回微信订单列表。", result: "订单可查看"),
        ]),
        .init(name: "企业微信小程序", steps: [
            .init("首页加载门店任务", "bubble.left", "tmycminienterprise", "pages/index/index.js",
                  "企微小程序首页按门店和任务筛选条件请求任务列表。"),
            .init("查询并返回任务", "list.bullet", "tesla", "StoreTaskFacadeImpl.pageTaskList",
                  "通过 superapi 调用门店任务服务，返回任务列表供首页展示。", result: "门店任务可查看"),
        ]),
    ]

    static let appointmentTraffic: [Self] = [
        .init(name: "高德预约", steps: [
            .init("接收预约请求", "calendar", "tesla", "AppointmentFacadeImpl.create",
                  "根据渠道参数识别来源，校验联系人和预约时段。高德端具体界面动作待核实。"),
            .init("检查门店与库存", "storefront", "tesla", "AppointmentOpenApiService.create",
                  "解析渠道商品，校验门店、可预约库存与重复预约，组装预约单。"),
            .init("创建预约单", "doc.badge.plus", "scfservice", "AppointmentOrderFacade.batchCreateAppointment",
                  "服务履约接收预约单创建请求，返回创建结果。"),
            .init("记录渠道单号关联", "link", "tesla", "AppointmentOpenApiService.addThirdAppointment",
                  "保存三方单号与养车预约 ID 的关联，返回预约 ID。", result: "预约 ID 可查"),
        ]),
        .init(name: "高德闲忙同步", steps: [
            .init("消费门店识别消息", "video", "tesla", "StoreCameraListener.consume0",
                  "消费门店车位识别消息，符合条件时触发实时闲忙同步。"),
            .init("计算可用工位", "square.grid.2x2", "tesla", "PushDataToThirdService.syncStoreRealTimeBusyLeisureToGaoDe",
                  "结合门店和工位信息计算闲忙，映射到高德门店后推送。"),
            .init("推送闲忙状态", "arrow.up.right", "tesla → 高德", "PushDataToThirdService",
                  "调用高德同步，养车侧可查推送日志与响应。", result: "推送结果可查"),
        ]),
        .init(name: "华为车机 · 预约", steps: [
            .init("车机发起预约", "steeringwheel", "引望 ADS 云 → canary", "YinwangController.create",
                  "车机预约由引望 ADS 云调用养车接口，canary 校验请求并解析门店、服务和时段。"),
            .init("创建洗车预约", "calendar.badge.plus", "scfservice", "AppointmentOrderFacade.createAppointment",
                  "canary 通过预约服务创建预约单，下游返回养车预约 ID。"),
            .init("关联并返回预约 ID", "link", "canary → 引望", "YinwangOrderService.create / query",
                  "按引望订单号保存养车预约 ID，创建响应返回预约 ID。引望也可按原订单查询预约状态。", result: "预约可查"),
        ]),
        .init(name: "华为车机 · 查闲忙", steps: [
            .init("查询门店可约情况", "steeringwheel", "引望 ADS 云 → canary", "YinwangController.shopInfos",
                  "使用门店 ID 查询空闲状态、可约时段和可用服务。"),
            .init("读取服务库存", "square.grid.2x2", "saleinventory", "ShopInventoryFetcher.batchFetchRaw",
                  "按门店和服务 SKU 查询库存及锁定量。"),
            .init("返回闲忙与时段", "arrow.up.right", "canary → 引望", "YinwangShopInfoService.shopInfos",
                  "汇总库存时段，计算门店空闲类型，随查询响应返回可约时段和服务。", result: "闲忙与时段可查"),
        ]),
    ]

    static let redemptionTraffic: [Self] = [
        .init(name: "美团／高德／抖音／快手／车点点", steps: [
            .init("识别平台券码", "ticket", "ultra", "ThirdUnifyFacade.routeCode",
                  "从服务端接收券码的入口开始。平台购买动作和门店端调用动作待核实。"),
            .init("验券与核销", "checkmark.seal", "ultra → 渠道", "ThirdUnifyFacade.queryCodeContent / writeOff",
                  "按渠道委派对应 Flow。核销成功后进入异步创单分支。"),
            .init("创单并回填", "doc.badge.plus", "ultra → b2ctradecenter", "THIRD_CANAL_ASYNC_CREATE_ORDER",
                  "消费创单消息，交易中心落单后将养车订单号回填到验券流水。", result: "订单可查", asyncInput: true),
        ]),
        .init(name: "闪购／天猫轻店／大客户", steps: [
            .init("识别渠道与查券", "ticket", "ultra", "ThirdUnifyFacade.routeCode / queryCodeContent",
                  "闪购、轻店和企客各有渠道路由和验券规则。"),
            .init("核销已有服务单", "checkmark.circle", "ultra → scfservice", "ServiceOrderFacade.verifyOrderUnified",
                  "核销承接已有履约服务单。大客户包括企客 API 与企客请购，详细核销交接见三方对接。", result: "履约结果可查"),
        ]),
    ]

    static let retailTraffic: [Self] = [
        .init(name: "淘宝／天猫安装", steps: [
            .init("查看淘内安装", "arrow.up.right.square", "三方对接", "淘内安装",
                  "查看安装工单入单、SP 服务单入单和安装核销。", destinationScene: "淘内安装"),
        ]),
        .init(name: "天猫官旗", steps: [
            .init("触发平台取单", "clock", "ttrade → extgateway", "LoadTaobaolOrderJob.process",
                  "定时调用淘宝拉单。业务清单包含养车官方、汽车用品、电动车三个旗舰店，各店铺与拉单配置的对应待核实。"),
            .init("接收淘宝订单", "doc.badge.plus", "ttrade", "NewTBOrdersEventListener",
                  "消费网关转发的淘宝订单，解析并提交交易。", result: "订单可追踪", asyncInput: true),
        ]),
        .init(name: "抖音商城", steps: [
            .init("通知或定时拉单", "tray.and.arrow.down", "ttrade → tradeextgateway", "DoudianPullOrderNotifyEventListener / LoadDoudianOfficialStoreOrderJob",
                  "接订单通知定向拉取，也有官店定时拉单。"),
            .init("接收抖店订单", "doc.badge.plus", "ttrade", "DoudianOrderEventListener.doConsume",
                  "消费抖店订单消息，进入交易订单处理。", result: "订单可追踪", asyncInput: true),
        ]),
        .init(name: "天猫国际", steps: [
            .init("消费国际订单消息", "tray.and.arrow.down", "ttrade", "TmallGlobalOrdersEventListener",
                  "从已确认的国际订单消息接收处开始。消息生产方和平台侧触发待核实。"),
            .init("提交并通知", "doc.badge.plus", "ttrade", "TmallGlobalOrdersEventListener.submitOrders",
                  "提交交易单，建单成功后发交易提交成功通知。", result: "交易单可查"),
        ]),
        .init(name: "天猫超市", steps: [
            .init("接收猫超创单请求", "cart", "ttrade", "TtradeFacadeImpl.createTmallSpmarketOrder",
                  "从已确认的交易接口开始。校验单号与地址，按平台订单号防重。上游调用方待核实。"),
            .init("转换并提交订单", "doc.badge.plus", "ttrade → b2ctradecenter", "TtradeSpmarketServiceImpl.submitTmallSpmarketOrders",
                  "转换猫超订单，再由交易集成调用创单接口，返回本次创单结果。", result: "返回创单结果"),
        ]),
        .init(name: "猫超一盘货", steps: [
            .init("接收待发货通知", "tray.and.arrow.down", "天猫 ASCP → tradeextgateway", "MaoChaoOneInventoryController.addAscpOrder",
                  "接收猫超一盘货直营的待发货订单通知，验签后按 MAOCHAO 来源处理。"),
            .init("发入单消息", "envelope", "tradeextgateway", "TmallGloabalOrderServiceImpl.createOrder",
                  "转换平台报文并发布 EXTGATEWAY_SALE_TMALL_GLOBAL。网关可向平台回报接收，交易落单另由消费者处理。"),
            .init("消费并提交交易", "doc.badge.plus", "ttrade", "TmallGlobalOrdersEventListener",
                  "共用天猫国际订单消息入口，按 MAOCHAO 识别猫超来源。提交成功后发送交易提交成功消息。", result: "交易提交结果可查", asyncInput: true),
        ]),
    ]
}
