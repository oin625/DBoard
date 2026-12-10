import SwiftUI

struct BizMapDomain: Identifiable {
    var id: String { name }
    let name: String
    let icon: String
    let color: Color
    let scenes: [BizMapScene]
}

struct BizMapScene: Identifiable {
    var id: String { name }
    let name: String
    let items: [String]

    init(_ name: String, _ items: String...) {
        self.name = name
        self.items = items
    }

    func matches(_ keyword: String) -> Bool {
        name.localizedCaseInsensitiveContains(keyword)
            || items.contains { $0.localizedCaseInsensitiveContains(keyword) }
    }
}

extension BizMapDomain {
    static let threeChannel = "三渠到店核销"

    static let inventory: [Self] = [
        .init(name: "车主流量", icon: "person.2", color: .blue, scenes: [
            .init("自有阵地", "iOS", "Android", "HarmonyOS", "微信小程序", "企业微信小程序"),
            .init("外部预约", "华为车机", "高德", "门店预约与闲忙"),
            .init("外部下单核销", "美团", "高德", "抖音", "快手", "闪购", "轻店", "车点点", "大客户"),
            .init("安装与零售入口", "淘宝／天猫安装服务", "三家天猫养车旗舰店", "抖音商城", "天猫国际", "天猫超市", "天猫一盘货"),
        ]),
        .init(name: "用户与会员", icon: "person.crop.circle", color: .indigo, scenes: [
            .init("注册与会员卡", "用户注册", "主卡／副卡／体验卡", "会员卡开通续费", "会员卡＋X", "双卡活动"),
            .init("成长与积分", "成长积分", "积分抵扣"),
            .init("车辆与档案", "车辆管理", "车型库", "新车／二手车／保险线索"),
            .init("服务记录与评价", "检测单", "报价单", "工单", "服务报告", "评价"),
        ]),
        .init(name: "商品与服务", icon: "storefront", color: .teal, scenes: [
            .init("商品导购", "保养导购", "轮胎", "Feeds", "商品簇", "搜索推荐"),
            .init("门店服务", "门店主页", "洗车预约", "美容", "华为车机／高德预约"),
            .init("上门与救援", "电瓶上门", "搭电救援"),
        ]),
        .init(name: "交易与营销", icon: "tag", color: .orange, scenes: [
            .init("卡券与权益", "套餐卡", "优惠券", "会员卡", "积分抵扣"),
            .init("交易活动", "随机立减", "雨天半价", "秒杀", "拼团", "分销", "合并购"),
        ]),
        .init(name: "三方对接", icon: "arrow.triangle.branch", color: .cyan, scenes: [
            .init(threeChannel, "美团", "高德", "抖音", "快手", "闪购", "轻店", "车点点", "大客户", "券码路由／查券／核销", "门店与商品关联", "分账", "三渠入驻"),
            .init("淘内安装", "淘宝／天猫安装服务", "四项淘内安装服务"),
            .init("实物履约", "官旗／抖店对接", "库存", "商品", "拉单", "发货", "网关", "隐私", "验签", "物流"),
            .init("企业客户", "企客 API", "企客请购"),
        ]),
        .init(name: "运营与触达", icon: "bubble.left.and.bubble.right", color: .pink, scenes: [
            .init("企微与车主 CRM", "企微获客", "企微群运营", "车主 CRM"),
            .init("评价与口碑", "评价归集", "口碑好店", "美团／大众点评／抖音"),
            .init("消息与门店运营", "消息中心", "项目超市"),
            .init("搜索增长", "GEO", "SEO"),
        ]),
        .init(name: "共享底座", icon: "square.3.layers.3d", color: .mint, scenes: [
            .init("基础数据", "车型库", "地址库", "适配库"),
            .init("开放平台与数据", "开放平台网关", "数据／BI"),
            .init("车主研发工作台", "audi", "业务查询", "故障诊断", "订单构造", "专项联调", "修复补偿", "运营配置", "研发交付", "技能问答"),
        ]),
        .init(name: "AI 能力", icon: "sparkles", color: .purple, scenes: [
            .init("AI 车管家", "Deep Agents", "卡片渲染", "有状态 MCP", "联网搜索"),
            .init("链路与质量", "Smith 链路追踪", "对话质量评估"),
        ]),
    ]
}
