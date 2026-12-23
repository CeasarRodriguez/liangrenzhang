export interface BallPurchase {
  amount: number;
  merchant: string;
  channel: string;
  time: number;
}

// Treat all text from the screen as untrusted. Only return the transaction fields.
export function parsePaymentPage(text: string, now: number): BallPurchase | undefined {
  if (!/支付成功|付款成功|交易成功|已支付|已付款|商户消费|扣款成功|支出金额/.test(text) ||
    /验证码|充值|提现|收款到账|收入金额|已收款|交易收入|转账|收款成功|退款|已退|还款|冻结|理财|红包|失败|撤销|预授权|余额宝转|港币|美元|USD|EUR/.test(text)) {
    return undefined;
  }
  // 交易成功也可能是收入，要求同时出现明确的支出标记。
  if (!/支付成功|付款成功|已支付|已付款|付款方式|支付方式|商户消费|扣款成功|支出金额|实付|(?:^|\n)\s*[-−]\s*[¥￥\d]/.test(text)) {
    return undefined;
  }
  const amountPattern = /(?:[¥￥]|实付(?:金额)?|支付金额|付款金额|支出金额|合计付款)\s*[:：]?\s*[-¥￥]?\s*(\d{1,9}(?:,\d{3})*(?:\.\d{1,2})?)(?![0-9.,])|(?:^|\s)-?\s*(\d{1,9}(?:\.\d{1,2})?)\s*元|(?:^|\n)\s*[-−]\s*(\d{1,9}(?:,\d{3})*(?:\.\d{1,2})?)\s*(?=\n|$)/g;
  const amounts = new Set<number>();
  let match = amountPattern.exec(text);
  while (match !== null) {
    const pieces = (match[1] || match[2] || match[3]).replace(/,/g, '').split('.');
    amounts.add(Number(pieces[0]) * 100 + Number((pieces[1] || '').padEnd(2, '0')));
    match = amountPattern.exec(text);
  }
  if (amounts.size !== 1) return undefined;
  const cents = Array.from(amounts)[0];
  if (cents <= 0 || cents > 99999999999) return undefined;
  const name = text.match(/(?:商户全称|商户名称|商家名称|商家全称|收款方|付款给|交易对象|商户)\s*[:：]?\s*([^\n¥￥，,：:]{1,40})/);
  const merchant = name && !/\d{5,}|卡号|尾号|订单号|交易单号/.test(name[1]) ? name[1].trim() : '';
  const date = text.match(/(20\d\d)[年.\/-](\d{1,2})[月.\/-](\d{1,2})日?\s+(\d\d?):(\d\d)(?::(\d\d))?/);
  const time = date ? new Date(Number(date[1]), Number(date[2]) - 1, Number(date[3]),
    Number(date[4]), Number(date[5]), Number(date[6] || '0')).getTime() : now;
  const parsed = new Date(time);
  if (date && (parsed.getFullYear() !== Number(date[1]) || parsed.getMonth() + 1 !== Number(date[2]) ||
    parsed.getDate() !== Number(date[3]) || Number(date[4]) > 23 || Number(date[5]) > 59)) return undefined;
  if (!Number.isFinite(time) || time > now + 300000 || time < now - 30 * 86400000) return undefined;
  const channel = text.includes('微信') ? 'wechat' : text.includes('支付宝') ? 'alipay' : '';
  return { amount: cents, merchant: merchant, channel: channel, time: time };
}
