// Run the production ArkTS parser as plain TypeScript with the installed toolchain.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const ts = require(path.join(process.env.TOOL_HOME, 'hvigor/hvigor/node_modules/typescript'));
const source = fs.readFileSync(path.join(__dirname,
  '../../app/ohos/entry/src/main/ets/bridge/PaymentText.ets'), 'utf8');
const js = ts.transpileModule(source, {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
});
const parser = {};
require('node:vm').runInNewContext(js.outputText, { exports: parser });
const now = new Date(2026, 11, 23, 10).getTime();
const parse = text => parser.parsePaymentPage(text, now);
const receipt = parse('微信支付\n支付成功\n￥28.50\n商户名称：清晨咖啡\n支付时间 2026-12-22 09:32:15');
assert.equal(receipt.amount, 2850);
assert.equal(receipt.merchant, '清晨咖啡');
assert.equal(receipt.channel, 'wechat');
assert.equal(receipt.time, new Date(2026,11,22,9,32,15).getTime());
assert.equal(parse('支付宝\n交易成功\n实付金额：1,200.50\n收款方：商店').amount, 120050);
assert.equal(parse('扣款成功\n9.9元').amount, 990);
assert.equal(parse('微信支付\n交易成功\n-38.80\n支付方式 零钱').amount, 3880);
for (const text of ['没有金额', '余额 999元', '交易成功 +¥28.50', '支付成功 ¥5.00 2026-11-31 02:11:00', '支付成功 0元', '支付成功 ¥10.00 ¥20.00',
  '退款成功 50元', '转账交易成功 30元', '收款成功 ¥120', '付款成功 ¥12.345',
  '支付成功 冻结 10元', '还款成功 100元', '验证码 123456 支付成功 100元']) {
  assert.equal(parse(text), undefined, text);
}
console.log('HarmonyOS payment text fixtures passed');
