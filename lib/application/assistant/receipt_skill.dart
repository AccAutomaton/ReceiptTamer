import 'package:dart_agent_core/dart_agent_core.dart' as core;

/// Domain knowledge only. The model decides when to consult it and what to
/// query. A skill never gets a second path for writing business records.
class InvoiceMatchingSkill extends core.Skill {
  static const id = 'invoice_matching';
  InvoiceMatchingSkill()
    : super(
        name: id,
        description: '核对外卖订单与餐饮发票。适用于销售方和店名不同、配送费、跨月、同店多笔合开及多组候选。',
        systemPrompt: '''
先核对订单和发票是否已入账、已有关系。把票面销售方与订单店名分开，历史样本用 seller_history 查现行关联。样本和金额都是证据，不是自动绑定规则。
一张发票可对应一笔或多笔同店订单，开票可跨月。比较订单日期、开票日期、店铺和餐次，结合已知可开票金额、实付配送费。实付合计通常不小于票面。差额只在有证据时解释，单凭同额、历史多数或日期先后不能作唯一判断。
例如票面 56.80 元，甲店两笔 31.60 和 28.20 合计 59.80 元，比票面多 3.00 元。乙店一笔恰好 56.80 元。若均有依据且无法排除其中一组，应并列门店、日期、实付合计和差额，让用户选。不要把 3.00 元断言为配送费。
同批中明确的先处理，歧义项等确认。确认后重新核对当前单据及关联状态，已关联至其他发票的订单不得抢占。只按真实提交的回执报告成功数量。
''',
      );
}
