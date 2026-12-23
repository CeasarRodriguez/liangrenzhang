package com.k1ngmew.liangrenzhang

import java.time.Instant
import java.time.LocalDateTime
import java.time.ZoneId

internal data class Payment(val cents: Long, val channel: String, val merchant: String, val time: Long)

internal object PaymentParser {
    private val excluded = Regex(
        "未支付|未付款|交易未完成|充值|提现|低至|满减|满额|有机会|限时|即享|返现|可享|验证码|动态码|动态密码|校验码|口令|" +
            "转账|转出|转入|收款成功|收款到账|收钱到账|收款通知|收入|入账|红包|退款|退回|退货|冲正|撤销|撤消|还款|理财|基金|余额宝转|" +
            "预授权|冻结|失败|取消|待付款|待支付|待扣|将于|即将|未成功|优惠券|领券|积分兑换|免密支付开通|美元|美金|港币|欧元|外币|USD|HKD|EUR|OTP",
        RegexOption.IGNORE_CASE
    )
    private val bank = Regex("银行|信用社|农商行|农信|农行|工行|招行|建行|中行|交行|邮储|民生信用卡|平安信用卡|^95\\d{3,9}\\s")
    private val spent = Regex("实付|付款金额|支付金额|微信支付凭证|支付成功|成功支付|付款成功|成功付款|消费|刷卡|扣款|扣费|支出|支付了|付款给|向.{1,32}付款|快捷支付|网上支付|完成支付|已付款|已支付|已扣")
    private val currency = Regex(
        "(?:人民币|CNY|RMB|[¥￥])\\s*(\\d+(?:[,，]\\d{3})*(?:\\.\\d+)?)(?![\\d.]|[,，]\\d)" +
            "|(?<![\\d.])([0-9][0-9,.，]*)\\s*(?:元|人民币)"
    )
    private val amount = Regex("(?:\\d{1,9}|\\d{1,3}(?:,\\d{3}){1,2})(?:\\.\\d{1,2})?")
    private val merchant = Regex("(?:商户(?:名称)?|商家|收款方|交易对象|付款给|支付给|消费于|交易商户)\\s*[:：]?\\s*([^，,。；;\\n【】¥￥]{1,50})")
    private val payee = Regex("(?:向|在)\\s*([^，,。；;\\n【】¥￥]{1,40}?)\\s*(?:付款|消费|支付)")
    private val timestamp = Regex("(?:(20\\d\\d)[年/-])?(\\d{1,2})[月/-](\\d{1,2})[日 ]?\\s*(\\d{1,2}):(\\d{2})(?::(\\d{2}))?")

    fun parse(source: String, title: String, body: String, posted: Long): Payment? {
        if (body.isBlank() || body.length > 2000 || title.length > 120) return null
        val text = "$title\n$body"
        if (excluded.containsMatchIn(text) || !spent.containsMatchIn(text)) return null
        when (source) {
            "wechat" -> if (!Regex("^(?:微信支付|微信收付通|微信支付凭证|WeChat Pay)(?:$|[：: ·])").containsMatchIn(title)) return null
            "alipay" -> if (!Regex("支付成功|付款成功|支付宝|已付款|扣款成功|扣费成功|消费提醒|支付提醒|付款提醒").containsMatchIn(title)) return null
            "sms" -> if (!bank.containsMatchIn(text) || !Regex("消费|刷卡|支出|扣款|支付|扣费|已扣").containsMatchIn(text)) return null
            else -> return null
        }
        val transaction = text.split(Regex("可用余额|账户余额|余额[为:：人民币\\d]|可用额度|剩余额度|当前余额|活期余额|余款"), limit = 2).first()
        if (Regex("\\d[,，]\\d{1,2}(?!\\d)").containsMatchIn(transaction)) return null
        val values = currency.findAll(transaction).map {
            val n = it.groupValues.drop(1).first { part -> part.isNotEmpty() }.replace('，', ',')
            if (!amount.matches(n)) return@map -1L
            val parts = n.replace(",", "").split('.')
            parts[0].toLong() * 100 + (parts.getOrNull(1) ?: "").padEnd(2, '0').toLong()
        }.toSet()
        val cents = values.singleOrNull()?.takeIf { it > 0 } ?: return null
        val channel = when {
            source != "sms" -> source
            "财付通" in text || "微信" in text -> "wechat"
            "支付宝" in text -> "alipay"
            else -> ""
        }
        val name = (payee.find(text) ?: merchant.find(text))?.groupValues?.get(1)
            ?.split(Regex("\\s*(?:交易时间|支付时间|付款时间|支付方式|金额|订单号|卡号|尾号|\\d+\\.\\d+元)"))
            ?.first()?.trim()?.takeUnless { Regex("\\d{5,}|验证码|人民币|发来|^\\d").containsMatchIn(it) } ?: ""
        val time = timestamp.find(text)?.groupValues?.let { fields ->
            runCatching {
                val zone = ZoneId.systemDefault()
                val now = Instant.ofEpochMilli(posted).atZone(zone)
                var date = LocalDateTime.of(fields[1].toIntOrNull() ?: now.year, fields[2].toInt(), fields[3].toInt(),
                    fields[4].toInt(), fields[5].toInt(), fields[6].toIntOrNull() ?: 0).atZone(zone)
                if (fields[1].isEmpty() && date.isAfter(now.plusMinutes(5))) date = date.minusYears(1)
                date.toInstant().toEpochMilli()
            }.getOrNull()
        } ?: posted
        return Payment(cents, channel, name, time)
    }
}
