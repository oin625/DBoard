extension BizMapRoute {
    static let productGuide: [Self] = [
        .init(name: "保养方案与商品", steps: [
            .init("查询适配方案", "car", "canary", "ShoppingGuideFacadeImpl.queryUpkeepProgramCompositeAdaptations",
                  "以车型和保养选择为入口查询组合适配；保养周期也有独立查询接口。"),
            .init("匹配可替换商品", "square.stack", "canary", "ShoppingGuideService.queryUpkeepProgramCompositeAdaptations",
                  "按保养方案类目计算适配商品。商品变更时重新处理替换约束，再为候选填充价格与活动。"),
            .init("聚合门店服务与权益", "storefront", "canary → 商品／会员权益", "ShoppingGuideService.queryUpkeepProgramCompositeAdaptations",
                  "按服务 SKU 聚合门店服务及价格，补券、赠品和会员标签后返回组合方案。"),
            .init("查看商品详情", "doc.text", "canary", "ItemDetailFacadeImpl.queryUpkeepItemDetail",
                  "按选中商品查询详情，确定关联服务 SKU，并查询适用券模板。", result: "保养商品可查看", inputLabel: "点商品"),
        ]),
        .init(name: "保养周期查询", steps: [
            .init("按车型请求周期", "calendar", "canary", "ShoppingGuideFacadeImpl.queryUpkeepPeriodData",
                  "单独提交周期查询条件，交给 UpkeepPeriodService。"),
            .init("返回保养项目周期", "list.bullet", "canary", "UpkeepPeriodService.queryUpkeepPeriodData",
                  "以车型匹配各保养项目适用的周期信息，返回供车主查看。", result: "项目周期可查"),
        ]),
        .init(name: "轮胎导购", steps: [
            .init("请求适配规格", "car", "canary", "TyreService.queryAdaptiveSpecifications",
                  "按车型查询适配规格，作为轮胎挑选条件。"),
            .init("查区域可售轮胎", "magnifyingglass", "canary", "TyreFacadeImpl.pageQueryTyresSupportDistrictSale",
                  "区域可售列表经过独立轮胎查询入口，列表与详情分开请求。", inputLabel: "选规格"),
            .init("返回轮胎详情", "doc.text", "canary", "ItemDetailFacadeImpl.queryTyreItemDetail",
                  "点击具体商品后查轮胎详情，供客户端展示。", result: "详情可查看", inputLabel: "点商品"),
        ]),
        .init(name: "Feeds 与商品簇", steps: [
            .init("请求推荐流", "rectangle.grid.1x2", "canary", "FeedsStreamFacadeImpl.pageQueryFeeds",
                  "接收分页和推荐条件，按入口执行缓存读取或推荐流查询。"),
            .init("检索 Feeds", "magnifyingglass", "canary → 搜索服务", "FeedsStreamService.searchFeeds",
                  "转换搜索参数，调用 CarAppFeedsReference，取得推荐候选。"),
            .init("补齐商品与商品簇", "square.stack", "canary → ic", "FeedsStreamService.convertFeeds",
                  "按商品 ID 查订单商品信息，按簇 ID 批量读簇内轻量商品，转换成客户端卡片。"),
            .init("查看商品簇详情", "doc.text", "canary → ic", "CarAccessoryItemClusterDetailService.queryCarAccessoryItemClusterDetail",
                  "点商品簇后查簇明细和内部商品，按用户上下文补齐展示信息。", result: "推荐与详情可查看", inputLabel: "点商品簇"),
        ]),
    ]

    static let storeServices: [Self] = [
        .init(name: "门店与可约库存", steps: [
            .init("查附近洗车门店", "storefront", "canary → ES", "AppStoreFacadeImpl.nearQueryList",
                  "按门店列表入口和车主位置构造地理查询。洗车场景 entryType=11，门店列表按条件补商品价格、用户信息以及口碑。"),
            .init("补齐门店预约信息", "calendar", "canary → saleinventory", "ServiceInventoryFacadeReference.setStoreAppoint",
                  "洗车分支批量填充门店预约和库存信息，返回供车主挑选。", result: "可约门店可查"),
        ]),
        .init(name: "门店主页详情", steps: [
            .init("查询门店详情", "storefront", "canary → ES", "AppStoreFacadeImpl.getStoreInfo",
                  "按门店 ID 读门店索引。有位置时计算距离，查不到门店时返回空结果。"),
            .init("补用户与展示信息", "doc.text", "canary", "AppStoreFacadeImpl.getStoreInfo",
                  "登录时按条件查收藏和会员信息，并根据配置处理客服链接的展示。", result: "门店详情可查看"),
        ]),
        .init(name: "到店预约", steps: [
            .init("查看有效时段", "calendar", "ultra", "ReserveFacadeImpl.queryEffectiveTimeSegmentList",
                  "按门店、日期和服务 SKU 请求有效预约时段。"),
            .init("校验并提交预约", "checklist", "ultra", "ReserveCommandService.submitReserve",
                  "确认预约时校验服务、门店和预约限制，构造履约预约请求。", inputLabel: "确认预约"),
            .init("创建并返回预约单", "doc.badge.plus", "scfservice → ultra", "AppointmentOrderReference.createAppointment",
                  "履约服务创建预约单，返回预约 ID。美容独立入口和特殊规则待核实。", result: "预约 ID 可查"),
        ]),
        .init(name: "华为车机／高德", steps: [
            .init("查看外部预约", "arrow.up.right.square", "车主流量", "外部预约",
                  "查看引望与高德的预约、闲忙查询和推送。", destinationScene: "外部预约"),
        ]),
    ]

    static let roadsideServices: [Self] = [
        .init(name: "电瓶上门导购", steps: [
            .init("按位置筛供应范围", "location", "canary", "BatteryQueryService.queryAdaptiveBatteries",
                  "用经纬度判断上门供应商范围，准备车型、选项、位置及区域查询条件。"),
            .init("查适配电瓶", "bolt.car", "searchcenter", "InstallServiceBatteryFacade.queryAndFilterBatteryItems",
                  "按车型和区域筛选电瓶商品，返回候选商品。"),
            .init("补质保和优惠标签", "tag", "canary → 商品／优惠", "BatteryQueryService.queryAdaptiveBatteries",
                  "按商品 ID 查质保信息，筛选后补适用券标签。建工单、派单通知和核销完工见同图分支。", result: "可选电瓶可查"),
        ]),
        .init(name: "上门／救援创建履约单", steps: [
            .init("接收销售履约建单任务", "envelope", "scfcoord", "CreatSaleFulfilServiceNoticeTaskImpl · CreateSaleServiceNoticeServiceImpl",
                  "从已确认的销售履约任务起。BizSceneJudger.appHomeService 识别养车 App 或微信小程序的 HOME_SERVICE、RESCUE 订单。"),
            .init("读取服务单和上门地址", "doc.text", "scfcoord → scfservice", "CreateSaleAppVmmServiceTenonAbility.executeAbility",
                  "按原交易 ID 查已有服务单和明细，与上门地址一并组装车主服务单。救援转上门时可附带来源工单和师傅信息。"),
            .init("保存车主服务单与明细", "tray.and.arrow.down", "scfservice", "AppVmmServiceFacadeImpl.saveAppVmmOrder · AppVmmServiceCmdServiceImpl.doSaveAppVmmOrder",
                  "按入口的幂等检查处理重复请求，保存车主服务单及服务明细。服务单 ID 用于后续同步师傅和核销。", result: "车主服务单可查"),
        ]),
        .init(name: "上门／救援派单通知", steps: [
            .init("履约单登记师傅接单", "person.badge.plus", "scfservice", "AppVmmServiceFacadeImpl.updateWorkerRo",
                  "按服务单提交师傅与接单时间，命令服务校验状态并更新工单，工单生成 WORKER_UPDATE 事件。"),
            .init("消费师傅变更事件", "envelope", "scfservice → canary", "MQListenerOrderDispatch.consume0",
                  "订阅 VMMSERVICE_EVENT_NOTICE_WORKER_UPDATE，消费履约服务单上的首次派单或改派消息。"),
            .init("核对交易单与售后", "checklist", "canary → 交易／售后", "OrderDispatchService.handBiz",
                  "从履约明细找交易单，区分上门和搭电救援。有历史售后的订单跳过通知。"),
            .init("通知车主派单结果", "bell", "canary → 短信／App", "OrderDispatchService.sendMsg",
                  "读取核销码，按上门、搭电或救援转电瓶组装短信；养车 App 渠道另发 Push。终点是派单通知，交付完成以履约记录为准。", result: "派单通知已提交"),
        ]),
        .init(name: "上门／救援核销完工", steps: [
            .init("按核销码提交履约核销", "checkmark.seal", "scfservice", "AppVmmServiceFacadeImpl.verifyAppVmmOrderByVerifyCode",
                  "校验核销码、端口和批次号；已成功的批次幂等返回。"),
            .init("核销关联服务单", "list.bullet", "scfservice", "AppVmmVerifyOrderCmdServiceImpl.appVmmVerifyOrder",
                  "读取车主服务单和明细，按关联服务构造并执行核销命令。"),
            .init("写回工单完工状态", "tray.and.arrow.down", "scfservice", "VmmServiceOrderRepository.update · VmmServiceDetailRepository.updateStatus",
                  "核销成功后将车主服务单写为 VMM_DONE 并更新明细。按服务单 ID 查完工状态，按核销批次查核销结果。", result: "工单完工可核对"),
        ]),
        .init(name: "救援转电瓶后退原单", steps: [
            .init("销售履约全部核销", "envelope", "scfcoord → canary", "SALE_FULFIL_SERVICE_VERIFY_FINISH",
                  "监听销售履约全部核销消息，只处理养车 App 或微信小程序的上门服务单。"),
            .init("按来源订单查可退明细", "list.bullet", "canary → 售后查询", "SaleFulFilServiceVerifyFinishListener.consume0",
                  "从履约扩展字段取 sourceOrderNo。缺少来源订单或无可退明细时结束。"),
            .init("为原救援单发起退款", "arrow.uturn.backward", "canary → 售后", "AfterSalesService.applyForRefund",
                  "按可退明细提交系统退款申请。申请结果与实际到账分别核对，原救援订单号可用于查询售后状态。", result: "原单退款申请可查"),
        ]),
        .init(name: "会员搭电换胎找门店", steps: [
            .init("打开会员搭电换胎权益", "bolt.car", "tmycapph5", "BenefitBlocks · /batteryRescue",
                  "车主点会员权益入口，页面取得位置后开始查询附近门店。"),
            .init("按位置查救援门店", "location", "tmycapph5 → canary", "batteryRescue.loadStorePage · AppStoreFacadeImpl.nearQueryList",
                  "以服务 SKU 100004290、定位和分页条件查门店。列表标记营业状态及是否超过 3 公里免费范围。"),
            .init("打开门店详情或联系门店", "phone", "tmycapph5 → App／浏览器", "batteryRescue.openStore · contactStore",
                  "可进入门店详情，或通过 App 电话选择及网页拨号联系门店。线上履约建单和核销见同图分支。", result: "门店可联系"),
        ]),
        .init(name: "搭电救援入口", steps: [
            .init("识别搭电意图", "bolt", "tesla", "ElectricRescueHandler.getIntentionType",
                  "AI 工具分发命中搭电救援类型。"),
            .init("返回救援入口卡", "rectangle.portrait", "tesla → 客户端", "ElectricRescueHandler.getIntentionCardResponse",
                  "组装搭电救援入口卡。页面如何提交交易单仍待核实；已确认的履约建单、派单通知和核销完工见同图分支。", result: "返回救援入口卡"),
        ]),
    ]

    static let cardEntitlements: [Self] = [
        .init(name: "用户可用优惠券", steps: [
            .init("提交用券条件", "ticket", "promotioncenter", "CouponFacadeImpl.getAvailableCoupons",
                  "按用户和查询条件进入可用券查询，缺少必要参数时返回业务错误。"),
            .init("读取并筛选可用权益", "checklist", "promotioncenter", "CouponService.getAvailableCoupons",
                  "基于券账户及适用条件返回当前可用券。下单占用和核销仍需区分各交易入口。", result: "可用券可查"),
        ]),
        .init(name: "订单完成后回写券", steps: [
            .init("收到用券订单完成事件", "envelope", "ordercenter → promotioncenter", "CouponWriteOffListener.doConsume",
                  "消费 B2CORDER_TRADE_SUCCESS，只处理有订单号且优惠明细中含券的订单。"),
            .init("按用券订单查券实体", "ticket", "promotioncenter", "UserCouponQueryService.pageUserCouponSimple",
                  "按用券订单号和天猫养车 App 渠道查用户券实体。"),
            .init("写回交易核销完成", "tray.and.arrow.down", "promotioncenter", "CouponEntityRepository.updateByPrimaryKeySelective",
                  "逐个更新券实体的 verifyFinished。该字段记录关联交易完成，查询和下单占用各有自己的入口。", result: "券完成标记可查"),
        ]),
        .init(name: "到店套餐卡查询", steps: [
            .init("按门店和商品查卡", "creditcard", "tesla", "AiAgentController.queryPackagesByStoreIdAndItemId",
                  "将选定门店和商品 ID 交给套餐卡查询引用。"),
            .init("查询可售套餐卡", "list.bullet", "tesla → 套餐卡服务", "PackageCardFacadeV2Reference.getListByStoreIdAndItemId",
                  "返回符合门店及商品范围的套餐卡。购买、发卡和到店用卡是后续入口。", result: "匹配套餐可查"),
        ]),
        .init(name: "官旗套餐卡售卖与开卡", steps: [
            .init("从官旗订单事件查商品", "envelope", "订单消息 → canary", "MQListenerOrderSuccess · MQListenerOrderDelivery · OpenCardService.receiveMessage",
                  "交易完成和销售出库完成监听可进入同一官旗处理逻辑。按订单号查交易和商品，跳过已关闭订单及有售后的商品行。"),
            .init("查商品卡模板并提交开卡", "creditcard", "canary → marketcenter", "PackageCardFacadeV2Reference.openPackageCard · SetMealCardTicketFacadeImpl.createPackageCard",
                  "用商品查套餐卡模板，附订单和用户资料请求开卡。按条件可走延时开卡。卡服务受理后投递 PENDING_OPEN_CARD_MQ_TAG。"),
            .init("消费开卡请求并写卡实体", "tray.and.arrow.down", "MQ → marketcenter", "OpenPackageCardInnerOnsListener · BaseOpenCardHandler.openCard",
                  "线上场景按开卡订单防重，生成卡实体、开卡账单及权益明细；同一监听也支持线下账单的结果通知。", result: "卡实体与开卡账单可查", inputLabel: "异步"),
        ]),
        .init(name: "车主刷新套餐卡核销码", steps: [
            .init("按卡实体请求新码", "qrcode", "ultra → marketcenter", "UltraPackageCardVerifyCodeFacade.refreshVerifyCode",
                  "校验卡实体和登录用户，交给 marketcenter 核对卡归属；卡已用完等业务错误返回调用方。"),
            .init("返回新码和有效时间", "clock", "marketcenter → ultra", "PackageCardVerifyCodeFacadeImpl.refreshVerifyCode",
                  "刷新该卡核销码，接口返回 code 和 remainingSeconds。车主端二维码页面仍待核实。", result: "核销码与有效期可查"),
        ]),
        .init(name: "门店结算验卡码", steps: [
            .init("工单结算提示验卡", "ticket", "ycsaas／ycsaasmobile", "Order/Checkout · WorkOrderCheckout/Apply",
                  "结算返回需验证用卡时弹出验证窗，按卡实体列出须验证的非门店卡。"),
            .init("逐卡录码或改用短信", "qrcode", "ycsaas／ycsaasmobile", "handleCardVerifySubmit · handleCardVerifyScan",
                  "PC 按卡录入核销码，移动端调用扫码桥接并支持手输。两端都可切换到短信验证。"),
            .init("随工单结算重提", "arrow.left.arrow.right", "门店端 → storesaas", "/superapi/storesaas/OrderPayFacade/payOrder",
                  "提交工单与订单标识，扫码分支随 cardDiscounts 提交各卡的 verifiyCode，短信分支提交统一验证码。"),
            .init("按状态完成支付或查看结果", "checkmark.circle", "ycsaas／ycsaasmobile", "submitOrder · toPayResult",
                  "payStatus 为 10 时继续支付，为 20 时打开支付结果。套餐卡消费与剩余次数另到用卡记录核对。", result: "工单结算结果可查"),
        ]),
        .init(name: "批量校验卡核销码", steps: [
            .init("按卡实体逐张校验", "checklist", "marketcenter", "PackageCardVerifyCodeFacadeImpl.batchVerifyCode",
                  "按卡实体 ID 和码逐张验证，失败时返回卡实体清单及错误。"),
            .init("全批通过后刷新码", "arrow.clockwise", "marketcenter", "PackageCardVerifyCodeService.refreshVerifyCode",
                  "全部匹配后尝试逐卡刷新，让旧码失效。刷新异常记日志，实际消费扣次见同图分支。", result: "验码结果可查"),
        ]),
        .init(name: "套餐卡占用与核销", steps: [
            .init("按订单占用卡权益", "ticket", "marketcenter", "PackageCardUseFacadeImpl.occupyCardEntityResource",
                  "持卡消费按订单提交占用请求。取消占用走 freeCardEntityOccupy，F6 有独立占用入口。"),
            .init("按用卡订单提交核销", "checkmark.seal", "marketcenter", "PackageCardUseFacadeImpl.writeOffCardEntity",
                  "收到实际核销请求后，由用卡服务处理消费账单及卡实体扣次。"),
            .init("更新余额与消费明细", "tray.and.arrow.down", "marketcenter → MQ", "PackageCardUseServiceImpl.writeOffCardEntity",
                  "更新消费账单、卡实体及权益次数，核销后可发 CARD_ENTITY_WRITE_OFF 消息。用订单号或卡实体 ID 核对消费和剩余次数。", result: "扣次与消费账单可查"),
        ]),
        .init(name: "会员卡开通与续费", steps: [
            .init("查看会员卡链路", "arrow.up.right.square", "用户与会员", "注册与会员卡",
                  "查看主卡开通、续费和卡周期。", destinationScene: "注册与会员卡"),
        ]),
        .init(name: "订单积分抵扣", steps: [
            .init("查看积分抵扣链路", "arrow.up.right.square", "用户与会员", "成长与积分",
                  "查看积分试算、扣减与流水。", destinationScene: "成长与积分"),
        ]),
    ]

    static let tradePromotions: [Self] = [
        .init(name: "订单随机立减", steps: [
            .init("订单请求计算优惠", "cart", "ultra", "RandomDiscountFacadeImpl.calculateOrderDiscount",
                  "实际执行从 ultra 的订单计算接口开始，要求用户、订单号和金额。canary 的 RandomDiscountReference 另调用预估接口。"),
            .init("匹配活动与限额", "tag", "ultra", "RandomDiscountService.calculateOrderDiscountByRequest",
                  "判断用户、订单与活动是否匹配，再进入实际随机立减执行。"),
            .init("计算金额并记账", "tray.and.arrow.down", "ultra", "RandomDiscountService.executeDiscount",
                  "按订单校验并发和额度，记录立减及预算占用。取消、退款由相应消息处理释放或调整。", result: "金额与预算可核对"),
        ]),
        .init(name: "雨天半价权益", steps: [
            .init("查询权益展示", "cloud.rain", "canary", "VipRainyFacade.queryVipRainyDayCouponBanner",
                  "查询雨天权益横幅，并按用户读取领取记录。"),
            .init("校验并领取", "ticket", "canary → 权益服务", "VipRainyFacade.receiveVipRainyDayCoupon",
                  "校验登录和会员身份，体验卡不可领，按 RAIN 场景申请临时权益。", result: "返回领取结果", inputLabel: "用户领取"),
        ]),
        .init(name: "秒杀确认单", steps: [
            .init("查活动与商品", "timer", "canary → coserviceability", "HelpSecKillActivityService.getSecKillActivity",
                  "按用户查活动候选，筛出可展示的活动。"),
            .init("组装秒杀确认单", "cart", "canary", "OrderSimpleSecKillService.handler",
                  "订单确认入口按活动价格和商品类型组装套餐卡、轮胎或普通商品确认数据。", result: "确认单可查看", inputLabel: "进入确认单"),
        ]),
        .init(name: "活动优惠及权益使用", steps: [
            .init("计算活动优惠", "percent", "promotioncenter", "PromotionCalculateActivityServiceImpl.promotionEquity",
                  "按订单计算活动优惠方案，返回供确认单展示。"),
            .init("提交并使用权益", "creditcard", "promotioncenter", "PromotionCalculateActivityServiceImpl.promotionAndUseEquity",
                  "提交时转权益使用参数，返回计算及使用结果。", result: "优惠使用结果可查", inputLabel: "提交订单"),
        ]),
        .init(name: "拼团判定与记优惠", steps: [
            .init("更新订单参团状态", "person.3", "promotioncenter", "ActivityRecordFacadeImpl.finishActivityTaskRecord",
                  "按订单找到参团记录并加锁，更新记录，再按团任务查已支付成员。"),
            .init("达到人数后发送结果", "envelope", "promotioncenter → MQ", "NczCustomerActivityRecordServiceImpl.finishActivityTaskRecord",
                  "按活动配置比较人数。达到阈值时更新任务成功和参与记录，提交事务后发 SPELL_GROUP_TASK_ACTIVITY_SUCCESS。另有团到期消息处理路径。"),
            .init("按订单存优惠明细", "tray.and.arrow.down", "MQ → promotioncenter", "SpellGroupActivitySuccessListener.doConsume",
                  "开关启用时，按每条消息的订单号和会员 ID 调用 MarketingPreferentialService 保存优惠明细，失败告警。", result: "团状态与优惠可核对"),
        ]),
        .init(name: "分销活动关系", steps: [
            .init("按活动查询关系", "point.3.connected.trianglepath.dotted", "promotioncenter", "DistributionActivityApiImpl.queryActivityRelation",
                  "接收活动关系查询，校验查询参数。"),
            .init("返回用户活动关系", "person.2", "promotioncenter", "DistributionActivityQueryServiceImpl.queryActivityRelation",
                  "返回分销活动下的用户关系。佣金支付与结算去向还需核对对应订单。", result: "活动关系可查"),
        ]),
        .init(name: "会员卡合并购", steps: [
            .init("试算会员卡营销", "creditcard", "promotioncenter", "PromotionCalculateMemberCardServiceImpl.promotionEquity",
                  "转换会员卡订单参数，按会员卡活动方案试算。"),
            .init("提交权益并写活动记录", "tray.and.arrow.down", "promotioncenter", "PromotionCalculateMemberCardServiceImpl.promotionAndUseEquity",
                  "提交订单时执行权益计算与使用，在对应分支保存活动记录。开卡链路见注册与会员卡。", result: "活动记录可查", inputLabel: "提交订单"),
        ]),
    ]

    static let crmAndWeCom: [Self] = [
        .init(name: "企微获客与欢迎语", steps: [
            .init("企微回调新增联系人", "person.badge.plus", "企业微信 → canary → MQ", "EnterpriseWechatController.enterpriseWechatUserCallback",
                  "接收企微回调并将事件发到 ENTERPRISE_WECHAT_MSG。"),
            .init("按来源匹配欢迎内容", "text.bubble", "MQ → tesla → 企业微信", "EnterpriseWechatListener.consume0 · WelcomeMsgService.sendWelcomeMsg",
                  "处理 add_external_contact，查询联系人与跟进员工，通过来源 state 匹配联系码和欢迎语。"),
            .init("发欢迎语并更新来源计数", "tray.and.arrow.down", "tesla → 企业微信／ES", "WelcomeMsgService.sendWelcomeMsg",
                  "按配置发送欢迎内容或使用员工配置；匹配到联系码时更新 addedUserNum。", result: "欢迎语与联系码计数可核对"),
        ]),
        .init(name: "企微群变更同步", steps: [
            .init("接收建群、变更或解散", "person.3", "企业微信 → canary → MQ", "ENTERPRISE_WECHAT_MSG",
                  "群变更走同一回调消息，消费端按 change_external_chat 区分入群、建群、群资料变更和解散。"),
            .init("同步群资料及状态", "arrow.triangle.2.circlepath", "tesla → 企业微信／ES", "EnterpriseWechatListener.consume0 · GroupChatService.updateWechatGroup",
                  "按事件处理成员或群状态，并更新群详情。养车企业新建群时还会尝试预生成二维码。", result: "群资料与状态可查"),
        ]),
        .init(name: "企微群二维码", steps: [
            .init("按群查询入口码", "qrcode", "tesla", "GroupChatFacadeImpl.getGroupChatQrCode",
                  "接收群标识，从群记录读已保存二维码。"),
            .init("创建或恢复二维码", "bubble.left.and.bubble.right", "tesla → 企业微信", "GroupChatQrCodeService.getGroupChatQrCode",
                  "缺码时按企业和群加锁，再查已有结果，必要时创建或恢复。", result: "群二维码返回"),
        ]),
        .init(name: "车主 CRM 人群包", steps: [
            .init("创建或导入人群", "person.2", "ultra", "CrowdPackageFacadeImpl.create / saveImport",
                  "建立圈选配置或提交导入任务，保留人群包与导入任务标识。"),
            .init("执行同步并记实例", "arrow.triangle.2.circlepath", "ultra → 数据／ES", "CrowdPackageService.executeTask",
                  "根据人群包执行方式发起同步，写执行日志和实例 ID。"),
            .init("轮询并回填终态", "list.bullet", "ultra", "CrowdPackageStatusPollJob.scanAndExecute",
                  "按实例类型读取任务进度并结算运行日志，可查询完成或失败。下游投放需按触达任务另查。", result: "人群同步状态可查"),
        ]),
    ]

    static let reputation: [Self] = [
        .init(name: "抖音评价归集", steps: [
            .init("定时拉近期评价", "clock", "ultra → 抖音", "DouyinReviewSyncJob / DouyinReviewService.fullSyncRecentDays",
                  "按门店与时间范围同步评价源。"),
            .init("转换并写评价文档", "tray.and.arrow.down", "ultra → ES", "DouyinReviewService.fullSyncRecentDays",
                  "分页转换评价并批量写入评价索引；遇到日期边界结束。另有独立报文写入和删除检测入口。", result: "评价记录可查"),
        ]),
        .init(name: "口碑好店排序", steps: [
            .init("查询门店口碑数据", "star", "canary → 数据服务", "StoreFetchService / BigDataReference.getStoreReputation",
                  "按门店取得口碑标签和评分，填到门店查询对象。"),
            .init("结合口碑与距离排序", "list.number", "canary", "NearStoreQueryService.reputationSort",
                  "按功能配置启用排序，综合距离、评分、好店标识和营业状态，返回门店列表。", result: "门店排序可查看"),
        ]),
        .init(name: "口碑好店评价总结", steps: [
            .init("按门店读取近期评价", "star", "ultra → 数据服务", "StoreCommentAiSummaryJob.execute",
                  "按门店读近期评价并汇总输入，支持按数据渠道配置。"),
            .init("生成并保存摘要", "sparkles", "ultra → AI → MySQL", "StoreCommentAiSummaryServiceImpl.upsertSummary",
                  "生成中文评价总结，必要时纠偏，按门店保存摘要与评价数。"),
            .init("查询门店摘要", "doc.text", "ultra", "StoreCommentFacadeImpl.getStoreCommentAiSummary",
                  "读取门店最近摘要，按配置及可见范围返回。", result: "摘要可查看"),
        ]),
    ]

    static let messagingAndOperations: [Self] = [
        .init(name: "App 通知推送", steps: [
            .init("查看消息推送链路", "arrow.up.right.square", "车主流量", "自有阵地",
                  "查看手机三端推送、延时消息及发送结果。", destinationScene: "自有阵地"),
        ]),
        .init(name: "人群 Push 与站内信", steps: [
            .init("提交人群触达请求", "person.2", "tesla", "PushFacadeImpl.sendByCrowd",
                  "按人群包 ID、平台和消息内容创建触达任务。"),
            .init("拉成员并分批推送", "bell", "tesla → 推送平台", "PushTaskService.sendCrowdTask",
                  "拉取人群成员，按平台与批次提交推送，记录任务和成功批次。"),
            .init("按选项提交站内信", "envelope", "tesla → 消息中心", "NoticeSendReference.saveCrowdNotice",
                  "启用站内信时单独提交，可取得 noticeMsgId。Push 任务按 pushMessageId 查详情。", result: "触达任务与受理可查", inputLabel: "可选"),
        ]),
        .init(name: "项目超市报名", steps: [
            .init("门店提交报名", "storefront", "ultra", "HubSignupServiceImpl.submitSignup",
                  "校验门店权限、报名窗口及玩法资格，检查选择项并构造货盘快照。"),
            .init("保存报名与审计", "tray.and.arrow.down", "ultra → ES", "HubSignupServiceImpl",
                  "按计划与门店更新报名记录，记录操作及报名商品。"),
            .init("补齐任务回执", "checklist", "ultra", "HubTaskReceiptSyncService.addStoreToPlanTasks",
                  "同步已有任务回执和门店快照；已创建活动还按条件补录外部门店配置。", result: "报名与任务可查"),
        ]),
        .init(name: "项目超市活动同步", steps: [
            .init("扫描报名窗口已结束的计划", "clock", "ultra", "HubPlanLifecycleJob · HubPlanLifecycleService.syncExpiredSignup",
                  "读取待同步计划，再按计划查询已通过的门店报名。"),
            .init("分玩法同步外部活动", "arrow.triangle.branch", "ultra → 对应活动系统", "HubPlanLifecycleService.syncSinglePlay",
                  "把报名门店按玩法与外部门店标识归集，选择各玩法处理器同步，已完成玩法可跳过。"),
            .init("回写计划同步结果", "tray.and.arrow.down", "ultra → ES", "HubPlanLifecycleService.syncExpiredSignup",
                  "保存玩法及计划同步状态。失败记录和告警用于定位，retrySyncPlan 是独立重试入口。", result: "计划同步结果可查"),
        ]),
    ]

    static let searchGrowth: [Self] = [
        .init(name: "站内主动搜索", steps: [
            .init("提交词与车主上下文", "magnifyingglass", "canary", "SearchFacadeImpl.search",
                  "接收关键词、车型、位置、类目及筛选条件，转换为统一搜索请求。热词、联想词和类目筛选各有查询接口。"),
            .init("检索商品、服务和门店", "list.bullet", "canary → searchcenter", "SearchService.search · UnifyAppReference.appSearch",
                  "把请求交给统一搜索，按搜索类型转换结果；轮胎结果补优惠，按条件附加总结提示。", result: "搜索结果可看"),
        ]),
        .init(name: "用户相关推荐", steps: [
            .init("按用户上下文请求推荐", "sparkles", "canary", "SearchFacadeImpl.recommend",
                  "相关推荐使用独立入口，将车型、区域和用户上下文转换为推荐请求。"),
            .init("取候选并返回结果", "list.bullet", "canary → searchcenter", "SearchService.recommend · UnifyAppReference.userRelated",
                  "查询相关候选并转换为展示对象。", result: "推荐结果可看"),
        ]),
        .init(name: "Feeds 商品流", steps: [
            .init("查看 Feeds 商品流", "arrow.up.right.square", "商品与服务", "商品导购",
                  "在商品导购图查看 Feeds 检索、商品与商品簇详情。", destinationScene: "商品导购"),
        ]),
        .init(name: "GEO 文章创作与发布", steps: [
            .init("提交文章创作请求", "square.and.pencil", "geo", "/api/article-creation/generate · generateArticle",
                  "文章创作页提交素材和提示配置，经 SSE 返回生成进度和结果。对应需求 R2610280002。"),
            .init("按渠道创建发布批次", "paperplane", "geo", "/api/content-publish/articles/[id]/publish · createPublishBatch",
                  "已选文章与目标渠道提交到发布接口，由发布服务创建批次。"),
            .init("官网取内容并生成文章页", "doc.text", "tmycofficial → geo", "geoContent.fetchGeoArticle · /story/[slug] · /news/[slug]",
                  "官网按 slug 取 GEO 正文，通过服务端输出文章页面、canonical 和 SEO 元数据，必要时跳到规范地址。", result: "官网文章页可查"),
        ]),
        .init(name: "官网内容抓取入口", steps: [
            .init("读取可进入索引的文章", "list.bullet", "tmycofficial → geo", "articleFeed.loadSeoArticleSummaries · /api/public/seo-articles",
                  "分页合并 GEO 和官网本地文章，过滤 noindex 内容，整理规范地址。"),
            .init("输出站点地图和内容清单", "globe", "tmycofficial", "/sitemap.xml · /llms.txt · /robots.txt",
                  "sitemap 和 llms.txt 提供抓取入口，robots.txt 指向站点地图。可核对文章 URL 是否进入清单，第三方实际收录需单独查询。", result: "抓取入口可核对"),
        ]),
        .init(name: "GEO 搜索表现监测", steps: [
            .init("查检测问题与结果", "chart.bar", "geo", "/api/matrix/questions · /api/matrix/results",
                  "按监测条件查询问题集和分析结果。对应需求 R2608100002。"),
            .init("读取分析明细与负向结果", "tablecells", "geo → 数据库", "matrix/results/route.ts",
                  "查询 prompt_analysis_detail 和 prompt_analysis_negative，返回供监测界面核对。采样执行和调度仍待核实。", result: "监测结果可查"),
        ]),
    ]

    static let referenceData: [Self] = [
        .init(name: "车型库层级", steps: [
            .init("以父级 ID 查车型", "car", "datacenter", "VehicleTypeFacadeImpl.getVehicleTypeChildren",
                  "校验车型 ID，按父节点查询下一层车型。"),
            .init("查库并返回子节点", "square.stack", "datacenter", "VehicleTypeServiceImpl.getVehicleTypeChildren",
                  "根据数据来源配置，走 F6 查询或车型数据库查询。另有显式查库接口，返回父节点下的车型列表。", result: "车型层级可查"),
        ]),
        .init(name: "地址行政区映射", steps: [
            .init("按行政区编码查询", "location", "datacenter", "AmapAreaFacadeImpl.queryAreaByAreaCodeOrId",
                  "接收区域类型及区域编码或 ID。二手车估值用高德城市编码发起这一查询。"),
            .init("读取城市和上级省份", "map", "datacenter", "AmapAreaServiceImpl.queryAreaByAreaCodeOrId",
                  "取得行政区及父级关联，供调用方组装城市名称和省份编码。", result: "城市映射可查"),
        ]),
        .init(name: "商品与车型适配", steps: [
            .init("查看车型和适配", "arrow.up.right.square", "用户与会员", "车辆与档案",
                  "查看车型详情、车型层级与轮胎规格适配。", destinationScene: "车辆与档案"),
        ]),
    ]

    static let gatewayAndData: [Self] = [
        .init(name: "开放网关请求", steps: [
            .init("接收网关请求", "network", "superapiplus", "ApiController.callApi",
                  "区分根路径、短链接和业务 API，正常业务请求交给 API 调用服务。"),
            .init("选择协议处理链", "arrow.triangle.branch", "superapiplus", "ApiCallServiceImpl.callApi",
                  "按请求类型和协议使用对应处理链，读取接口定义并构造调用上下文。"),
            .init("调用业务并回传结果", "arrow.left.arrow.right", "superapiplus → 业务服务", "RpcServicePipe.doProcess",
                  "按接口定义选择 HTTP 或 Dubbo，记录目标响应并交给网关输出。", result: "业务响应返回"),
        ]),
        .init(name: "数据服务读取", steps: [
            .init("发起业务数据查询", "chart.bar", "tesla", "WeComUserService.getUserStatistics",
                  "以车主 CRM 消费统计为例，按用户和门店组装数据查询条件。"),
            .init("查询数据集并转换", "tablecells", "tesla → 数据服务", "BigDataReference.queryCommonSql",
                  "按登记的数据集查询消费标签与统计结果，转换为 CRM 对象。BI 看板的定时任务需另查。", result: "统计数据可读"),
        ]),
    ]

    static let engineeringWorkbench: [Self] = [
        .init(name: "业务对象查询", steps: [
            .init("选择订单、卡券或商品", "magnifyingglass", "audi", "/order-detail · /member-card · /package-card · /coupon-query · /product-center",
                  "运营或研发拿到单号、用户 ID、券记录或商品线索时，进入对应对象的查询页。首页按环境和访问权限展示工具。"),
            .init("调用业务查询接口", "arrow.left.arrow.right", "audi → 订单／会员／营销／商品", "app/api/order-detail/route.js · queryOrderByOrderIdOrNo",
                  "以订单详情为例，校验单号后查业务服务，再返回订单及核销相关信息。会员卡、套餐卡和券各有独立查询口径。"),
            .init("核对状态与明细", "doc.text", "audi", "订单状态／卡实体与消费／用户券与模板",
                  "回到页面核对订单状态、卡的次数与消费、券模板与适用门店等。经营查询另有三渠核销统计、高德线索转化与淘宝店铺评分。", result: "业务记录可核对"),
        ]),
        .init(name: "链路诊断与日志", steps: [
            .init("输入故障线索", "exclamationmark.magnifyingglass", "audi", "/canal-issues · /canal-alerts · /reserve-check · /adapt-diagnose · /comment-center",
                  "可从三渠券码／流水、已知告警、预约记录、保养适配条件或评价问题进入。"),
            .init("关联上下游记录", "point.3.connected.trianglepath.dotted", "audi → 三方／业务服务／日志", "CanalSearchClient.jsx · app/api/reserve-check/query/route.js",
                  "三渠按可能的标识查核销、创单失败、券状态与回调；预约另查预约记录、违规拦截及历史。保养适配逐项查类目、灰度、商品和渠道。"),
            .init("定位异常环节", "doc.text.magnifyingglass", "audi", "app/api/trace-logs · /logs-hist",
                  "查看匹配的证据、原因和 trace；可回查渠道回调或服务日志。评价、门店预约分类、开卡礼、秒杀等各有专项排查入口。", result: "异常证据可追查"),
        ]),
        .init(name: "订单构造与验证", steps: [
            .init("选择要复现的订单", "cart", "audi", "/order-test · /order-flow",
                  "在订单构造台选会员卡、套餐卡、保养、洗美、轮胎、车品或上翻等链路，提供手机号、车辆及场景所需参数。"),
            .init("运行所选造单流程", "arrow.triangle.branch", "audi → 交易／推广等服务", "app/api/order-test/run/route.js · FLOWS",
                  "服务端校验并按 flow 分发。构造台还支持查询核销码和独立执行核销，按所选场景返回调用结果。"),
            .init("核对订单与核销结果", "checklist", "audi", "构造结果／订单详情",
                  "用生成的订单号、核销码及各步骤响应，对照要验证的业务状态。测试工作台另有预发推广数据生成和模拟关店入口。", result: "测试订单可复核"),
        ]),
        .init(name: "专项接口联调", steps: [
            .init("选择联调场景与环境", "slider.horizontal.3", "audi", "/test-console · tool-rooms.js",
                  "综合测试台聚合三渠券码、高德 V2、车点点锁券／预约、商城质保、双卡、新车线索及引望接口。"),
            .init("调用并对照接口响应", "arrow.left.arrow.right", "audi → 对应业务服务", "/third-test · /cdd-reservation · /double-card-test · /yinwang-test",
                  "按场景验证查券至核销、预约建退、开卡实体与门店快照、引望门店和订单接口等。HTTP 请求工作台另用于查看接口及流式响应。"),
            .init("复核结果及副作用", "checklist", "audi", "联调步骤响应／订单或卡实体",
                  "按场景核对 V1／V2 金额、券使用状态、预约单、卡实体、线索处理状态或完整响应。", result: "调用结果可对照"),
        ]),
        .init(name: "业务修复与补偿", steps: [
            .init("先查异常单和当前状态", "wrench.and.screwdriver", "audi", "/order-tools · /after-sale-tools · /canal-alerts · /canal-fix",
                  "从订单、售后单或渠道问题入口查看关联记录与可用操作。套餐卡售卖门店订正也有独立页面。"),
            .init("按工具执行补偿", "arrow.clockwise", "audi → 对应业务服务", "app/api/order-tools/event-retry/route.js",
                  "以订单事件为例，先按订单号查事件，再按选定事件 ID 调用重试。其他工具按各自场景处理同步、补发或售后节点。"),
            .init("复查处理结果", "checkmark.circle", "audi", "事件状态／订单详情／告警记录",
                  "根据工具返回值与业务记录再次核对。事件重试接口返回调用结果，最终订单状态可回到查询工具确认。", result: "补偿结果可复查"),
        ]),
        .init(name: "运营配置与审计", steps: [
            .init("按配置或计划检索", "list.bullet.rectangle", "audi", "/activity-audit · /channel-onboarding-access · /new-car-blacklist",
                  "按计划查活动生命周期与操作人；按渠道或门店查入驻访问范围；按车系查新车线索拦截范围。"),
            .init("查看记录或提交变更", "doc.text", "audi → 对应业务服务", "app/api/activity-audit · app/api/channel-onboarding-access",
                  "活动审计返回审批和操作信息。入驻范围、新车线索黑名单是可维护的配置工具；另有固定权益包批量发放入口。", result: "记录与变更结果可查"),
        ]),
        .init(name: "网关与应用交付", steps: [
            .init("选应用、方法或分支", "shippingbox", "audi", "/gateway-register · /app-release",
                  "网关录入按应用和环境查 Dubbo Facade 方法；应用发布台按应用或分支查制品与发布信息。"),
            .init("提交平台操作", "arrow.up.right.square", "audi → 网关／运维平台", "GatewayRegisterClient.jsx · app/api/app-release/route.js",
                  "网关端将所选方法交给接口录入流程；发布端按所选操作调用运维平台，可创建制品或提交发布。"),
            .init("查看平台返回状态", "doc.text", "audi", "接口录入结果／制品与发布任务",
                  "分别在工具内查看接口录入响应、制品和发布任务状态。", result: "交付状态可查"),
        ]),
        .init(name: "技能问答与任务", steps: [
            .init("选择技能并提交问题", "bubble.left.and.bubble.right", "audi", "/skill-agent · SkillAgentClient.jsx",
                  "按任务选择技能并输入问题，工作台把消息和技能上下文交给服务端。"),
            .init("接收任务响应", "text.bubble", "audi → Hermes", "/hermes/v1/chat/completions",
                  "页面读取流式响应，展示对话输出并支持中止生成。", result: "对话输出可查看"),
        ]),
    ]

    static let carAssistant: [Self] = [
        .init(name: "车管家对话与工具编排", steps: [
            .init("车主管家页发起对话", "bubble.left", "tmycapph5 → quattro", "chatV2/index.js · POST /v1/chat/completions",
                  "H5 在页面会话内复用 chatId，请求携带车辆、位置和端侧上下文，可按场景发送图文。"),
            .init("按会话编排业务工具", "arrow.triangle.branch", "quattro → MCP／业务工具", "agent/runtime.py · get_agent · stream_agent_events",
                  "Deep Agents 组合 MCP、本地和 UI 工具，按 thread_id 执行，Redis 保存会话检查点。"),
            .init("解析事件并渲染卡片", "rectangle.portrait", "quattro → tmycapph5", "agent/streaming.py · useEventSource.js · commonService.js",
                  "页面接收文本、过程摘要、card_ui 和 done，把 card_ui 映射为门店、商品、预约时段等组件。", result: "文字与业务卡片可见"),
        ]),
        .init(name: "对话中确认预约时段", steps: [
            .init("展示可选日期和时段", "calendar", "quattro → tmycapph5", "render_booking_date_slots · SelectionCard",
                  "收到卡片后，H5 把可用日期和时段映射为同一张选择卡。"),
            .init("确认时段并继续对话", "checkmark.circle", "tmycapph5 → quattro", "SelectionCard.send_msg · chatV2.socketSend",
                  "用户确认后回传后端提供的完整时间值到当前会话。选择时段与实际建单是两步，建单见同图 MCP 预约工具分支。", result: "时段选择已提交"),
        ]),
        .init(name: "SSE 工具与卡片", steps: [
            .init("接收流式请求", "bubble.left", "tesla", "SseController.streamAiEvents",
                  "接收工具名和请求上下文，创建 SSE 响应。"),
            .init("分发业务工具", "arrow.triangle.branch", "tesla", "IntentDispatch.dispatchStream",
                  "交给匹配的意图处理器。搭电救援等工具可产出结构化入口卡。"),
            .init("向页面返回事件", "rectangle.portrait", "tesla → 调用方", "SseEmitter",
                  "此入口通过 tesla SSE 输出工具事件。车管家 Deep Agents 对话编排见同图另一分支。", result: "流式响应可读"),
        ]),
        .init(name: "官方知识检索", steps: [
            .init("把业务问题交给知识工具", "text.bubble", "ultra", "AgentToolCollection.queryKnowledgeBase",
                  "处理会员权益、活动规则或服务介绍等通用问题，将问题交给知识查询工具。"),
            .init("检索知识库文档", "magnifyingglass", "ultra → tesla → AI 知识服务", "HelloController.searchKnowledgeV2 · AiReference.searchKnowledge",
                  "tesla 按设定数据范围发起检索，过滤距离不满足的结果，再抽取正文。"),
            .init("返回正文或未命中", "doc.text", "tesla → ultra", "CommonToolService.queryKnowledgeBase",
                  "查到时返回知识正文。没有内容或接口异常时，工具返回对应提示。外部联网搜索仍待核实。", result: "知识工具结果可看"),
        ]),
        .init(name: "MCP 预约工具", steps: [
            .init("接收工具请求", "network", "ultra", "McpServerConfig.agentRouter",
                  "注册 /agent 工具集合。当前服务端使用无状态传输，业务用户身份通过工具会话上下文解析。"),
            .init("解析会话再调工具", "person.crop.circle", "ultra", "AuthAwareToolCallback.call / SessionService.resolve",
                  "受保护工具在执行前解析业务会话，并把用户上下文传入回调。"),
            .init("提交预约到履约", "calendar.badge.plus", "ultra → scfservice", "BookingToolService.createBooking",
                  "工具交给 ReserveFacade 建单，返回预约 ID 或业务错误。", result: "预约 ID 可查"),
        ]),
    ]

    static let aiTraceAndQuality: [Self] = [
        .init(name: "工具请求追踪", steps: [
            .init("记录请求上下文", "list.bullet", "tesla", "SseController.streamAiEvents",
                  "服务日志记录工具名和会话标识，作为追踪流式请求的起点。"),
            .init("核对流式异常", "exclamationmark.circle", "tesla", "SseEmitter.onTimeout / onError",
                  "超时或连接异常写服务日志。quattro 的 LangSmith 追踪配置见同图另一分支。", result: "服务日志可核对"),
        ]),
        .init(name: "LangSmith 对话追踪", steps: [
            .init("配置对话追踪", "slider.horizontal.3", "quattro", "infrastructure/config.py · LANGSMITH_TRACING",
                  "读取追踪开关及目标项目配置，启用时向 LangSmith SDK 提供环境配置。部署端是否启用需查对应环境。"),
            .init("按会话运行对话及工具", "chart.bar.doc.horizontal", "quattro → LangSmith", "agent/runtime.py · stream_agent_events",
                  "Deep Agents 按 thread_id 流式运行。部署启用追踪时，可到配置的 LangSmith 项目查运行；评估样本、评分和回写待核实。", result: "启用后可查对话运行"),
        ]),
    ]
}
