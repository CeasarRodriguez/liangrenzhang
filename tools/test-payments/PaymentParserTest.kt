package com.k1ngmew.liangrenzhang

// Standalone JVM fixtures. No Android, network or real notifications required.
fun main() {
    val now = System.currentTimeMillis()
    fun parse(title: String, body: String, app: String = "sms") =
        PaymentParser.parse(app, title, body, now)
    val wx = parse("微信支付", "微信支付凭证\n付款金额：￥28.50\n商户名称：清晨咖啡", "wechat")
    check(wx?.cents == 2850L && wx.merchant == "清晨咖啡") { "WeChat receipt" }
    val alipay = parse("支付宝", "你已向城市超市付款 68.00元", "alipay")
    check(alipay?.cents == 6800L && alipay.merchant == "城市超市") { "Alipay purchase" }
    val card = parse("95588", "您尾号0000卡快捷支付（财付通）消费人民币1,225.30元，余额为8,000.00元。")
    check(card?.channel == "wechat" && card.cents == 122530L) { "SMS balance" }
    check(parse("模拟银行", "账户支出人民币18.5，余额人民币25.66")?.cents == 1850L)
    check(parse("95555", "您通过支付宝消费12元，余额33.5元")?.channel == "alipay")
    check(parse("模拟银行", "您于12月22日09:00消费9.99元，账户余额人民币5,800元")?.cents == 999L)
    check(parse("支付宝", "自动扣款成功，实付￥1.00", "alipay")?.cents == 100L)
    check(parse("微信支付", "支付成功，向小店付款0.05元", "wechat")?.cents == 5L)
    check(parse("支付宝", "支付成功 ￥1,23", "alipay") == null)
    check(parse("模拟银行", "支付宝消费退款入账 30.00元") == null)
    check(parse("好友小明", "支付成功 200元", "wechat") == null)
    check(parse("好友", "消费12元") == null)
    check(parse("微信支付", "支付成功 33.00元 优惠5元", "wechat") == null)
    check(parse("微信支付", "扣款0.00元", "wechat") == null)
    check(parse("支付宝", "你有一条新消息", "alipay") == null)
    for (skip in listOf("验证码", "转账", "退款", "冻结", "失败", "收款成功", "红包", "理财", "还款",
        "预授权", "取消", "未支付", "境外美元", "动态密码", "待付款", "即将", "充值", "提现", "冲正")) {
        check(parse("模拟银行", skip + "消费100元") == null) { skip }
    }
    println("Android payment fixtures passed")
}
