extension BizMapRoute {
    static let membership: [Self] = [
        .init(name: "App 手机号登录", steps: [
            .init("接收登录请求", "person.crop.circle", "canary", "UserLoginAppFacadeImpl.openLoginForApp",
                  "接收 App 手机号和验证码登录请求，委托用户中心。"),
            .init("处理登录", "person.badge.key", "usercenter", "UserCenterReference.openLogin",
                  "按养车 App 的来源和手机号登录方式调用用户中心。用户注册落库细节待核实。"),
            .init("返回用户信息", "checkmark.circle", "canary", "UserLoginAppService.openLoginForApp",
                  "组装登录结果，包括首次登录标记和首次登录时间。", result: "登录结果可查"),
        ]),
        .init(name: "主卡开通／续费", steps: [
            .init("按订单发开卡通知", "envelope", "ordercenter", "PlainOrderServiceImpl.noticeToOpenCard",
                  "按订单号和用户取订单，组装卡模板、商品、支付时间与订单标识，投递 NOTICE_OPENING_CARD。从已确认的通知接口画起。"),
            .init("消费并办理开卡", "creditcard", "marketingcenter", "MemberCardListener → MemberCardFacadeImpl.openMemberCard",
                  "校验会员卡类型与订单参数，按用户加锁后交给开卡业务。", asyncInput: true),
            .init("更新主卡和周期", "calendar", "marketingcenter", "MemberCardBizServiceImpl.openMemberCardForOrder",
                  "根据已有主卡状态选择开卡路径，记录购买记录和卡周期；适用时写入可领取的开卡赠品。"),
            .init("发开卡确认及变更", "checkmark.circle", "marketingcenter → MQ", "sendOpenCardConfirmMessage / MemberCardChangeNoticeService",
                  "按操作类型发送开卡确认与卡变更通知。订单开卡结果可用卡实体 ID、购买记录与周期核对。", result: "卡和周期可核对"),
        ]),
        .init(name: "副卡领取", steps: [
            .init("提交分享码", "ticket", "canary", "AppMemberCardFacadeImpl.receiveSecondCard",
                  "传入分享码、领卡人和可选车辆，识别主卡与领卡资格。"),
            .init("开通副卡", "creditcard", "marketingcenter", "ShareSecondaryCard.receive → MemberCardFacade.openSecondaryCard",
                  "根据主卡和领卡人信息提交开卡，按请求处理车辆绑定。"),
            .init("向领卡人返回结果", "checkmark.circle", "canary", "ShareSecondaryCard.receive",
                  "按会员卡服务返回确认领取结果，卡信息可再从会员卡查询入口确认。", result: "领取结果返回"),
        ]),
        .init(name: "体验卡领取", steps: [
            .init("校验领取资格", "person.badge.plus", "canary", "AppMemberCardBizService.receiveExperienceCard",
                  "按手机号获取或创建用户，校验新客资格和分享者剩余可领数量。"),
            .init("按体验卡模板开卡", "creditcard", "marketingcenter", "MemberCardFacade.openMemberCardStandard",
                  "canary 带领取人、车牌和体验卡模板发起开卡，以会员卡服务返回为准。"),
            .init("查询并持久化领取", "list.bullet", "canary", "AppMemberCardBizService.receiveExperienceCard",
                  "开卡成功后查卡 ID，按分享者与领取人写入领取记录。", result: "领取记录可查"),
        ]),
        .init(name: "会员卡到期提醒", steps: [
            .init("筛选到期会员卡", "calendar", "marketingcenter", "MemberCardRenewNoticeJob.execute",
                  "按有效期筛选临近到期或已过期的会员卡，发布相应类型的提醒消息。"),
            .init("消费提醒并处理标签", "tag", "nczmembercenter", "MEMBER_CARD_RENEW_NOTICE / VipCardRenewListener.consume",
                  "遍历消息中的用户，满足限流条件时处理会员标签。购买订单的开通和续费走独立分支。", result: "进入标签处理", asyncInput: true),
        ]),
    ]

    static let growthAndPoints: [Self] = [
        .init(name: "成长值累计", steps: [
            .init("读取交易完成消息", "envelope", "nczordercenter → point", "TRADE_SUCCESS / TradeSuccessListener.consume0",
                  "接收交易完成消息，按渠道筛选并查询订单明细和金额。"),
            .init("按订单规则算成长", "chart.line.uptrend.xyaxis", "point", "TradeSuccessListener.consume0",
                  "识别用卡、用券等权益，按订单金额和规则构造成长任务。"),
            .init("写成长流水与等级", "tray.and.arrow.down", "point", "GrowthService.addUserGrowth",
                  "按用户加锁、用业务幂等键防重，先写关联订单的成长流水，再创建或更新成长账户及等级。"),
            .init("查询成长账户", "magnifyingglass", "point", "GrowthFacadeImpl.getUserGrowth",
                  "按用户 ID 查询成长信息。", result: "成长值可查"),
        ]),
        .init(name: "积分抵扣试算", steps: [
            .init("确认订单时试算", "cart", "canary", "PointsCreditDiscountService.calculatePointsCredit",
                  "收集用户、门店和订单信息，发起可用积分与抵扣试算。"),
            .init("查账户并试算", "equal.circle", "point", "PointAccountQueryFacadeImpl.calculateOrderPointDeduct",
                  "读取可用积分，按用分开关、门店与订单条件分别计算抵扣和预计发放。"),
            .init("回显抵扣与预计发放", "checkmark.circle", "canary", "PointsCreditDiscountService.calculatePointsCredit",
                  "将试算结果交给订单确认流程。此次调用只计算金额与积分，实际扣减另走写接口。", result: "试算结果可查"),
        ]),
        .init(name: "订单积分扣减", steps: [
            .init("接收实际扣减", "minus.circle", "point", "PointAccountWriteFacadeImpl.deductPointForOrder",
                  "canary 的 PointAccountQueryReference.occupyVipPoints 接到了这一写接口。远端 master 尚未找到调用该封装的订单入口。"),
            .init("校验幂等与账户", "checklist", "point", "PointAccountService.deductPointInTransaction",
                  "按用户和业务标识查使用流水，已有流水时幂等返回。"),
            .init("更新余额和流水", "list.bullet.rectangle", "point", "PointAccountWriteService.deductFromUserAccount",
                  "事务内写扣减结果，可按用户及业务标识核对使用流水。", result: "扣减流水可查"),
        ]),
    ]

    static let vehicleArchive: [Self] = [
        .init(name: "车辆与车型资料", steps: [
            .init("请求车型扩展信息", "car", "canary", "CarFacadeImpl.getCarModelExtend",
                  "接收车型 ID 和可选的用户车辆 ID，交给 CarService 聚合查询。"),
            .init("读取车型资料", "books.vertical", "canary → 车型数据", "CarService.getCarModelExtend / CarModelReference",
                  "按车型 ID 读取扩展资料，再查车型类目与分层数据。"),
            .init("补充适配轮胎", "circle.circle", "canary", "CarService.getCarModelExtend",
                  "用同一车型 ID 查询适配轮胎规格，与车型扩展信息一起返回。", result: "车型与适配可查"),
        ]),
        .init(name: "新车线索", steps: [
            .init("接收购车线索", "car", "tesla", "AntCarFacadeImpl.submitNewCarClue",
                  "接收车系、城市和联系方式，交给新车线索服务。"),
            .init("校验并映射车系", "checklist", "tesla", "CarHomePriceService.submitNewCarClue",
                  "校验来源、车系黑名单和来源日限额，按汽车之家车系补齐品牌车系，生成 submitId。"),
            .init("提交线索给蚂蚁链", "arrow.up.right", "tesla → 蚂蚁链", "intellicar.Client.submitNewcar",
                  "通过 SDK 发送线索，matchSource 为 QC，携带汽车之家车系。代码可确认的下游边界到蚂蚁链响应。"),
            .init("保存并返回推送状态", "tray.and.arrow.down", "tesla → ES", "CarHomePriceService.submitNewCarClue",
                  "把提交记录和下游响应写入 b2c_car_owner_clue。响应缺推送状态时记为 PENDING，接口返回 pushResultCode 和 submitId。", result: "提交状态可查"),
        ]),
        .init(name: "新车线索补推", steps: [
            .init("定时查待补推记录", "clock", "tesla", "SyncAntCarJob.refreshStateAntCarJobExecute",
                  "定时任务查询近期 PENDING 和 NO_DEMAND 的线索记录。"),
            .init("批量重提原线索", "arrow.up.right", "tesla → 蚂蚁链", "intellicar.Client.batchcreateNewcar",
                  "重用原 submitId 和车系，调用蚂蚁链批量提交。"),
            .init("回写并查询状态", "list.bullet", "tesla → ES", "CarHomePriceService.refreshState / queryNewCarClueStatus",
                  "保存补推响应和状态，可按来源和 submitId 查询。", result: "补推状态可查"),
        ]),
        .init(name: "二手车估值", steps: [
            .init("提交二手车信息", "car", "tesla", "AntCarFacadeImpl.submitUsedCarInfo",
                  "从估值接口接收车辆资料，交给二手车估值处理。"),
            .init("映射车型与城市", "map", "tesla → datacenter", "CarHomePriceService.submitUsedCar",
                  "优先使用汽车之家车型 ID，缺失时按养车车型映射。通过城市编码查城市和省份。"),
            .init("请求估值", "chart.line.uptrend.xyaxis", "tesla → 蚂蚁链", "usedCarClient.queryUsedcar",
                  "按车型、城市、首登时间、里程和 leadId 请求估值。"),
            .init("保存线索与响应", "tray.and.arrow.down", "tesla → ES", "CarHomePriceService.submitUsedCar",
                  "以 leadId 写入 b2c_used_car_lead，保留平台响应或异常，并向调用方返回成功响应中的估值。", result: "估值与线索可查"),
        ]),
        .init(name: "支付宝车险", steps: [
            .init("接收车险请求", "shield", "tesla", "TemporaryFacadeImpl.postCarInsurance",
                  "接收车辆保险报价或提交请求，组装平台报文。"),
            .init("传给支付宝车险", "arrow.up.right", "tesla → 支付宝", "OpenApiClient.callApi",
                  "保存用户的支付宝标识映射，提交报价或投保请求，获取平台响应。"),
            .init("保存投保提交记录", "tray.and.arrow.down", "tesla", "CarInsuranceService.postCarInsurance",
                  "投保提交阶段写入推广记录与平台处理结果，报价调用直接返回平台结果。", result: "平台结果可核对"),
        ]),
    ]

    static let serviceRecords: [Self] = [
        .init(name: "检测单与服务报告", steps: [
            .init("请求报告明细", "doc.text", "canary", "AppServiceReportFacadeImpl.getCarServerReport",
                  "按检测 ID 或服务记录 ID 区分报告查询路径。"),
            .init("读取检测或到店记录", "doc.text.magnifyingglass", "canary → F6／门店 SaaS", "F6ReportFacadeService.getCarCheckReport / getArrivalRecordDetail",
                  "检测 ID 查检测明细；服务记录 ID 查到店记录和关联单据，并按条件校验归属。"),
            .init("聚合工单和检测单", "doc.on.doc", "canary", "ServerReportService.convertObject",
                  "服务报告按关联单据类型读工单、洗车单或检测单，聚合成报告。直接查检测单时组装单份报告。", result: "报告可查看"),
        ]),
        .init(name: "报价单同步", steps: [
            .init("接收报价单事件", "envelope", "canary", "BasicsFacadeImpl.notify",
                  "解析报价单事件。删除事件更新删除标记，其他事件进入明细同步。"),
            .init("按来源查明细", "list.clipboard", "门店 SaaS／F6", "OfferOrderService.sync",
                  "有组织标识走 SaaS 工单详情，其他情况查询 F6 报价单。"),
            .init("写报价单快照", "square.and.arrow.down", "canary", "OfferOrderService.sync",
                  "补齐签字状态和来源后，按报价单 ID 写入查询索引。", result: "报价记录可追踪"),
        ]),
        .init(name: "车主提交评价", steps: [
            .init("接收评价表单", "star", "canary", "UserCommentFacadeImpl.submitComment",
                  "按表单 ID 和用户查评价对象。交易单场景会补查订单信息。"),
            .init("查表单和交易单", "list.clipboard", "commentcenter／订单查询", "UserCommentFormService.submitComment",
                  "按表单查评价载体与对象，交易评价补查订单，组装发布请求。"),
            .init("提交评价并返回", "bubble.left", "commentcenter", "CommentCenterReference.publishComment",
                  "调用评价中心发布接口，由 canary 返回发布结果。服务单发布成功时，如有门店对象会额外调用门店任务接口刷新评价状态。", result: "返回发布结果"),
        ]),
    ]
}
