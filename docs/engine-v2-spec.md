# Engine v2 设计规格书（唯一事实来源）

> 版本：2026-12-12（v2.1 字节码裁决版）· 基于 `extracted/semantics-catalog.json`、GA 状态机结构分析，以及 `extracted/bytecode/analysis-report.md` 的字节码深挖裁决
> 原则：**数据已证实**的规则原样实现；**字节码已裁决**的规则按裁决实现；**仍为假设（A#）**的部分必须可配置、可测试、可随时替换；**native 黑盒**见 §11 清单。绝不把假设写成原作行为。
> 状态链（已从各状态 JSON 的 `NextStateAbilityClass` 字段证实）：
> `Start → PlayDrinkToBoard → ShuffleDrinksOnBoard → SelectTrickCard → SelectGlassPlayer ⇄ SelectGlassBartender → SelectedGlassBoth →（事件激活 Cheer）→ DrawCard → SuggestChangeRules → PlayDrinkToBoard`
> 另：`CustomDeck → 1stCheers`；`ChoiseSkillItem → SuggestChangeRules`；`ReduceAlcohol → PlayDrinkToBoard`（挂在 Cheer 链上的并发小状态，见 §2.9）。

## 1. 游戏宏观结构（数据已证实）

- 关卡共 5 个 `DA_GameLevel_01..05`。**不是线性 5 关直通**：
  - L1–L4：主线关卡，各 3 轮（round）。女神醉意上限：
    - L1: 6/12/18，L2: 36/42/48，L3: 66/72/78，L4: 108/138/168
  - L5：99 轮无尽模式，醉意上限 6 起步阶梯上涨，自 round 11 起重掷费用覆写为 60
- 晋级条件（`AdvanceCondition`）：
  - L2→ 需钥匙 `DA_KeyItem_Silver`（银匙）
  - L3→ 需钥匙 `DA_KeyItem_Gold`（金匙）
  - L4→ 需 `DA_KeyItem_GoddessFragment` 且 `bRequireScriptApproval`
  - L5→ 需 `RequiredLevelWinCount=3`
- **钥匙没收与归还（数据已证实，`KeyItemsLostOnLevelStart` / `KeyItemsReturnedOnWin`）**：
  - L3 `KeyItemsLostOnLevelStart = [DA_KeyItem_Silver, DA_KeyItem_Gold]`：进入 L3 首战时没收玩家持有的银匙与金匙；
  - L3 `KeyItemsReturnedOnWin = [{LevelWinCount: 3, KeyItems: [Silver, Gold]}]`：本关胜利 3 场后归还；
  - 仅 L3 有该字段，L1/L2/L4/L5 均为空。
  - **引擎语义裁决（实现注）**：归还的 `LevelWinCount` 门槛按**本关**胜场计 —— 否则跨关累计会使 L3 未进门即达标、语义不成立，故晋级新关卡时 `levelWinCount` 归零；归还只恢复曾被没收的钥匙（引擎以 `state.confiscatedKeys` 记录），从未拥有过的钥匙不凭空发放。`bRequireScriptApproval` 属剧情层把关，引擎默认放行（否则数据证实的没收机制在任何流程下均不可达）。
- 困难模式：女神上限 ×1.5（`HardModifiers.FamAlcoholMaxMultiplier`）
- 玩家初始醉意上限 14（`InitialAlcoholMax`）

## 2. 回合循环（字节码已裁决，2026-12-12）

```
Start → PlayDrinkToBoard → ShuffleDrinksOnBoard → SelectTrickCard
      → SelectGlassPlayer ⇄ SelectGlassBartender → SelectedGlassBoth
      → (Cheer 结算) → DrawCard → SuggestChangeRules → PlayDrinkToBoard …
```

### 2.1 先手判定（字节码裁决：A6 证伪）

- **不是硬币，是骰子**：`RandomIntegerInRange(1, 6)`，**≥4 玩家先手**（先选杯），否则梵先手。事件日志文本：「ダイスの目：{Rand}」。
- `BCS_MainGameSubsystem.bWonCoinFlip = (RandResult >= 4)`。
- **只在战斗开始掷一次**，整场战斗不变；没有每轮重掷的证据。技能 `GA_SkillEffect_FixCoinFlipResult`（对应 tag）可强制结果为 6。
- **1stCheers 固定玩家先选一杯**（CustomDeck → 1stCheers，OnGlassSelected 后激活 SelectGlassBartender）。
- **之后 ping-pong 交替选杯**：先手选一杯 → 另一方选一杯 → 每方选完即检查 `GlassPlacementHandler.IsSelectedByPlayerAndBartender()`，双方齐则进 `SelectedGlassBoth` 锁定，否则回到另一方选杯态。即选杯顺序由驱动状态机动态决定，不是固定"玩家先梵后"。
- 技能 tag `Drink.Twice.Fam`（连选两杯）与 `Drink.Skip.Player`（跳过玩家回合）走替代流程。
- **已证实**：酒保选杯 `Random Choice` = `RandomIntegerInRange(0, len-1)` 均匀随机索引 `Glasses On Board`，无任何权重/读心/难度调节（A2 证实）。

### 2.2 PlayDrinkToBoard（上桌与重掷，字节码已裁决）

- **桌面 3 杯制**：开局（1stCheers 与 PlayDrinkToBoard 均同）固定 `Drink Options[0..2]` **三杯上桌**——推翻旧版"6 杯发满"。每轮从牌堆补 3 杯一批（详见 §3 A7 裁决，模板语义存疑需复核）。
- 玩家可 `Reroll` 重掷：费用 = `BCS_MainGameSubsystem.GetCoinChangeFamRuleCost(RerollCount)`（**native 黑盒**，输入=已重掷次数，递增曲线公式未知；蓝图有一处 `+5` 死代码，非权威）。流程：扣费 `AddCoin(RerollCost × -1)` → `RerollCount += 1` → 重算费用。钱不够（`GetCoin() < RerollCost`）禁按。重掷实体行为：`ShuffleDrinkDeck(5)` + `TakeDrinkFromDeck` + `AddGlassToBoard` **一次一杯**换杯。
- 关卡级 `RerollCostBase` L2=20/L3=30/L4=40/L5=50，L5 round11+ 覆写 60（数据已证实）；L1 无 base——**假设 A1 仍未定**：native 对 base=0 的处理未知，`GetCoinChangeFamRuleCost` 黑盒挡路。
- `FreeChangeCountBonus` 免费重掷：字节码零痕迹，检查必在 native `GetCoinChangeFamRuleCost` 内部。
- **Accept 上桌时结算整桌奖励**（native 已裁决）：`CalcDrinkDeckBonus` → `AddCoin(BonusResult)`。公式（反汇编直读）：`Sum = Σ杯酒精 + 5×特殊杯数`；同一酒精值杯数×2 ≥ 总杯数 → **×1.5**；全部相同 → **×2**（不叠加）；再 `floor(v × 乘区1 × 乘区2)`（乘区默认 1.0）。

### 2.3 SelectTrickCard（出牌，字节码已裁决）

- **一回合可出多张卡**（`Restart V2` 循环）：用了一张卡后，若 ①`IsCanRunSkill?` 仍有可用卡、②该卡不带 `bForceMoveToSelectGlass`、③未触发 `IsTrickOveruseSelfDestructPending`（native），则回到选卡界面继续出；否则结束出牌进 SelectGlassPlayer。即出牌直到无可用卡/强制转选杯/自毁 pending 为止。
- `IsCanRunSkill?` 遍历全部手牌，任一 `CanUseTrick(item, outReason)`（native）为 true 即 Can=true。
- 诡计税：`GetTrickUseCoinCost()` native 返回税率，`NotifyTrickUsed` native 扣费（返回 false 打错误日志）；蓝图只做 UI（`OnTrickTaxPaid` 弹硬币 UI / `OnTrickUseCanceled` 取消分支）。**A17 税率 10 无证据，维持占位**。
- 用掉的卡 `RemoveCurrentSkillItem` 从手牌移除。
- `bForceMoveToSelectGlass` 的卡用后直进选杯，不可再出卡（覆盖双杯双饮）。
- 碎杯破局的"跳过玩家选杯"由独立 skill effect GA + gameplay tag 实现。
- **选杯后立即锁定**：OnGlassSelected → `SetSelectionEnabled(false)`，出牌阶段无回路，不可再出卡。

### 2.4 Cheer 结算核心（字节码裁决：A3 证伪，顺序确定）

**真实流程（严格按此实现）：**

1. 取杯求和（循环，每人最多 2 杯）：`TakeSelectedGlass` 取出所选杯，**每杯醉意 = `trunc(杯度数 × EffectToDrink.Multiplier)`，逐杯累加**为 Drink Alcohol Sum。循环 `LessEqual(Temp, 2)` 最多 2 轮（对应双杯双饮/错乱之钟——Cheer 本身不区分单双杯，靠杯数组长度，多杯仅追加演出 SE/动画）。
2. `UpdateFamDefeatSealedOnCheer(双方 DrinkDatas + Effects)`——native 终杯封印检测（§11-11）。
3. 播 cheer 动画。
4. **先 `Apply Drink Bartender`**：一次调用 `DrinkerStatus.Drink(全部杯数组, 全部效果数组)`（**不是逐杯调用**）→ `IsBustedBartender = NOT ret`（**Drink() 返回 false = 爆杯**）→ 显示梵结果。
5. 等待 `GetAlcoholUpdateEffectDuration(Drink Alcohol Sum Bartender) + 0.2` 秒。
6. **后 `Apply Drink Player`**：同样一次调用 Drink() → `IsBustedPlayer = NOT ret`；**且 `IsBustedBartender = IsBustedBartender OR 梵.DrinkerStatus.bBusted`**——玩家结算时 OR 进梵的 native bBusted 标志（native Drink() 内部可能补判梵，如转移类效果，字节码不可见）。
7. 显示玩家结果。
8. Busted 检查分派：`玩家爆+梵爆 → BustBoth`；仅玩家 → BustPlayer；仅梵 → BustBartender（嵌套方向：**玩家爆优先判，双倒在最内层**）。无人爆 → `Back to Deck()` 正常回收。
- 「强度动画」阈值：`Drink Alcohol Sum ≥ 4` 各自独立判定。

### 2.5 回收与补杯（字节码已裁决）

- **喝过的酒不消失**：`Back to Deck()` 遍历双方 Drink Datas，每杯 `AddDrinkToDeckRandom(drink, false)`——**随机插回牌堆**（不是丢弃，不是固定补新酒）。
- **每轮补 3 杯一批**：1stCheers 开局 `ShuffleDrinkDeck(5)` + 循环 3 次 `TakeDrinkFromDeck` + `AddGlassToBoard`——**开局也只上 3 杯**。推翻"6 杯发满"。

### 2.6 DrawCard（字节码裁决：不是主动抽牌，是被动收集）

抽卡 = 喝酒时**被动收集**技能卡，全部遍历执行：

1. 对本回合**玩家实际喝下的每杯酒**（`GetLastDrink().Drinks`）调用 native `drink.GetAdditionalSkillRandom(self)`——按酒的 `AdditionalSkills` 权重表抽一张（如查验70/双杯20/冷静10）。**有随机性，可能返回空**。**仅玩家喝下的酒生效，梵喝的不产卡；双杯双饮两杯各自独立抽奖**。
2. 若 `drink.AdditionalSpecialSkill` 非空 → **必给**该特殊技能卡，无概率。
3. 遍历 `Player.DrinkerStatus.DrawCardEffects`（卡效果注入的抽卡，如兴奋剂/碎杯），每个 effect 全量加入手牌，用后 `Array_Clear` 清空。

**手牌上限**（native 已裁决，A10 定案）：上限 = **玩家等级表 HandLimit（L1=2, L2-5=3, L6-10=4, L11+=5）+ HandLimitBonus 加成**；满手后 `AddCurrentSkillItem` **静默丢弃新卡不入牌**（`AllowOverLimit` 参数路径可绕过）；超限时的 `WB Cards.EnterDiscardMode()` 强制弃牌流是 UI 层补偿路径（蓝图裁决不变）。
**A4 已裁决为真**：`GetAdditionalSkillRandom` 轮盘赌加权；**每多一张同名卡在手，权重 × HandCountDrawDecay^张数（DA=0.7）**，pow 底数 clamp [0.01, 1.0]（反汇编直读+DA 交叉验证）。

### 2.7 SuggestChangeRules（字节码裁决：A5 证伪）

- 提案生成：native `SelectRandomFamSkillItem()` 加权抽取；连携伙伴由 native `GetSuggestedFamSkillPartnerID()` 给出，结果传入 `CS_Battle_FamRule_Suggest` 脚本——**连携概率计算全在 native**，`FamSkillComboBaseChance`（L2 0.4/L3 0.7/L4 1.0）的消费点不可见。
- **只有 Accept / Change 两键，无免费拒绝路径**：
  - **Accept**：`ApplyFamSkill(Fam Skill Data)`（native 生效）→ 更新图标 → `AddCurrentTurn(1)` → 进 PlayDrinkToBoard。**只有 Accept 路径有 ApplyFamSkill。**
  - **Change**：`PayFamRuleChangeCost()`（native 扣硬币）→ 重新提案；`GetCoin() < GetFamRuleChangeCost()` 钱不够禁按。费用公式 native 黑盒（§11-6）。
- 规则效果持续时间：**A12（持续一轮）仍未定**，`ApplyFamSkill` native 黑盒。

### 2.8 TP / 梵诡 NegaPulse（字节码裁决：A8 证实并精确化）

- **TP 满 3 → 触发梵诡选卡**：在 `ChoiseSkillItem`（BustBartender 胜利结算界面）检查 `TotalTP == 3` → `SetTotalTP(0)` 清零 + **免费 3 选 1 技能卡**（3 张摆上桌选 1）。TP 上限即 3。
- TP 的**累加全在 native `Drink()`**（推测按酒的 TP 1-3 字段跨回合累计直到满 3），蓝图无任何加法。
- **存疑点**：字节码仅此一处 `TotalTP==3` 检查，推测 TP 仅在胜利结算时结算；是否其他时机触发未知。
- NegaPulse 演出由 native `BCS_NegaPulseSubsystem` 驱动（reverse §28 第四轮全破解✅🟡）：喝酒动画期间 `ArmForDrinkAnimation` 武装，`NotifyDrinkAnimationFinished` 收尾。触发门 = **启用标志 && alcoholSum ≥ MinAlcohol(=5**，与 Drink() 烈酒标志互证）——纯视觉材质后期效果，无任何玩法数值产出。双倍规则 tag 命中时传 0（**隐藏演出**，不是加倍 TP），否则传本轮饮酒量；**「TP 加倍」机制不存在 —— reverse §28 裁决证伪**（TP 全链纯整数加法，无任何倍率；原任务书误读）。演出包络 attack=0.435/hold=0.07/release=0.835 已从 DA_NegaPulse uexp 直读，2D 适配为屏幕暗脉冲泛红 overlay（近似标注）。
- `GA_FamSkillEffect_ZeroTP` → 激活 `GA_Player_GodMode_TP`（空蓝图，作弊/调试用）。

### 2.9 醉意跨场与衰减（字节码已裁决）

- **战斗内无自然衰减**：`GA_MainGameState_ReduceAlcohol` 名不副实——全文只做等 `bIsFinished1stCheer` → `AddCurrentTurn(1)` + 发回合事件 → 进 PlayDrinkToBoard，**没有任何降醉意指令**。
- **跨场规则（确定）**：
  - 玩家：每场战斗开始 `SetCurrentAlcohol(0)`——**玩家醉意每场清零**。
  - 梵：玩家胜利 → `SetCurrentAlcohol(0)` 清零；玩家失败 → `DecreseFamAlcohol()`：`SetCurrentAlcohol(trunc(AlcoholCurrent × 0.1))`——**保留 10%**；同时 `DecreaseLP()` 扣命。
  - 胜利后 `AdvanceClearedRoundIndex()`。

### 2.10 爆杯分支与胜利奖励（字节码已裁决）

- `BustPlayer`：玩家醉倒 → 失败（GameOver）。
- `BustBartender`：酒保醉倒 → 玩家胜：
  - **硬币奖励**：`BCS_MainGameSubsystem.CalcVictoryCoinReward()`（**native 黑盒一次算**，§11-2）→ `AddCoin`。字节码里 `AddRewardByRandom` 只做 `Array_Random(RewardSkillItemOptions)` 选奖励技能项，与硬币无关。**A16 公式 40+level×15+round×10 无任何证据，证伪风险高，维持占位**。
  - **特殊道具**：`RewardSkillItemDatas` spawn 掉落桌面，玩家点击触发二选一（接受=收道具/拒绝=销毁继续下一个）；`bIsSpecial` 道具走 `Choise Get Special Item`。
  - **3 选 1 技能卡奖励**（A15 证实 3 候选）：`ChoiseSkillItem` 状态 `SkillItem Options[0..2]` 三张上桌选 1；同状态处理 TP 满 3 的梵诡选卡（§2.8）。加权抽取在 native。
  - **继续喝 vs 离开**：`OnSelectDrinkCoutinue` → Ending ID **6**；`OnSelectGoOutBar` → Ending ID **5**（WB_Ending_Kari 参数，实际语义由后续脚本/native 决定，推测为结算画面分流）。
  - **post-win 赌桌事件**：`bIsRecoverCoinFlip` 为 true 时胜利后 `Start CoinFlip()`——`RandomBool()` 50/50，正面则 `Shuffle(false)` + Restart 所有杯（恢复硬币）。
  - `MarkFamWon()` 决定播 CS_EVENT_010_00 或 CS_Battle_Win 脚本；胜利后进探索模式。
- `BustBoth`：双倒。

## 3. 牌桌与酒（数据已证实 + A7 部分证实）

- 牌桌模板：`DA_DeckTemplate00` 3强3弱 Rate60、`01` 4强2弱 Rate40、`02` 5强1弱、`03` 6强。**A7 部分证实（字节码）**：每轮补 3 杯一批证实；但**开局也是 3 杯上桌非 6 杯**——实际为「桌面 3 杯制 + 每轮补 3 杯」，"6 杯制发满"推翻。**模板语义存疑需复核**（3强3弱等构成如何映射到 3 杯制桌面，字节码未见消费点）。主规则 `DrinkDeckPatterns`（3杯型）是每轮分批补杯组合——此方向证实。
- 候选池 = 已解锁酒（`InitialUnlockedDrinks` + 灵魂解锁 + 女神规则混入）。
- 转换规则：源酒上桌/饮用时按 `DrinkTransformRules` 概率变身（水 -3 / 地狱生命之水 +9 等），`requireTargetUnlocked` 需目标已解锁。
- 酒的特殊字段：
  - `bDrawOnlyByTransform`：不进普通候选池
  - `bIsSpecial`：特殊酒（受「炼狱七宗罪」概率加成）
  - `bAlcoholFollowsBartender`：度数 = 梵当前醉意（阿斯塔龙舌兰 id120）
  - `AdditionalSpecialSkill`：特殊附带技能（喝下必给，§2.6）
  - `AdditionalSkills`：喝酒后概率获得技能卡（权重表，如查验70/双杯20/冷静10；抽取在 native）
  - `bIgnorePerGlassAlcoholEffects`：免疫单杯效果（水）
- TP：酒携带 TP 1-3。用途已裁决见 §2.8。

## 4. 酒诡卡系统（语义已证实，按 rank 数据）

等级（rank）：由 `RankRequiredAlcohol` 阈值决定——**A9 已裁决**：判定在 native `CanUseTrick`（反汇编直读）：4 档阈值表，**负值档 = 相对 alcoholMax 回退量**（如 [-4,-3,-2,-1] → `max(0, threshold + alcoholMax)`）；正值档有 alcoholMax 缩放系数（round-half-up）。用卡条件 = 当前醉意 ≥ 结算后需求值，外加 7 个其他原因码（封印/已用/诡计税付不起等，详见 reverse.md §11）。

10 张主动卡 + 2 族被动卡，完整效果表见 `semantics-catalog-report.md`。要点：

| 卡 | 效果核心 |
| --- | --- |
| 查验 | 揭示一杯；高 rank 概率额外随机揭示（30/60/90%） |
| 双杯双饮 | 选两杯喝；概率减半醉意上升（10/25/50%），用后直进选杯 |
| 冷静 | 自身醉意 -8/-10，上限 -3/-2/-1 |
| 恶魔的祝福 | 选杯度数 ×2/×3/×4/×5 |
| 错乱之钟 | 令梵喝两杯，失败率 50/30/10/0% |
| 碎杯破局 | 碎一杯跳过玩家选杯；抽卡得 1-2 查验 |
| 兴奋剂 | 按饮用杯数抽等量「恶魔之肝」 |
| 天堂地狱 | 硬币决定一杯变水/生命之水（转速 100/50/25/10%） |
| 呕吐之吻 | 本回合醉意转移给梵；下次抽牌后手牌清空/剩查验 |
| 重置一饮 | 手牌随机重铸；概率额外得查验 |
| 恶魔之肝 101-104 | 被动：饮酒醉意 -1~-4，2 回合消失 |
| 烂醉 201-204 | 被动：饮酒醉意 +1~+4，2 回合消失 |

- 用卡条件：玩家醉意 ≥ `requiredAlcohol`（脑雾规则 +20）。`bRequiresUnopenedGlass` 的卡需有未开杯。
- `bForceMoveToSelectGlass`：用后直接进入选杯且不可再出卡（§2.3）。
- 手牌上限：见 §2.6——允许超限 + 超限强制弃牌，数值 native。**A10 的 4 仍未证实**；灵魂 `HandLimitBonus` 可加成。
- 自毁卡：`SelfDestructTrick`=冷静，`SelfDestructUseCount`=3——**A11 部分证实（字节码）**：`IsTrickOveruseSelfDestructPending` 确实存在，触发后终止出牌循环并跳过选杯流程；但计数与"烧毁"语义在 native（§11-9），低优先实现。

## 5. 女神规则（19 条，描述已证实）

每轮 `SuggestChangeRules` 提案（只有 Accept/花钱 Change，§2.7），效果持续轮数 **A12 仍未定**（`ApplyFamSkill` native）。按类型分：

- **Rule 型**（改写规则）：双倍/三倍（硬币、度数、梵诡进度 ×2/×3）、恶魔谕令（梵喝酒降醉意）、终杯宣告（超醉才能打倒梵，否则恢复到上限-6）、梵的祝福（不喝比梵高度数的酒则上限-10）、诡计税（用卡耗硬币）
- **Bottle 型**（改候选池）：酒后水、地狱生命之水、阿斯塔龙舌兰（梵醉意减半+混入）、殊死一搏（只留 ≥5 度）、末日决战（只剩水/生命之水）
- **Card 型**（改手牌）：混沌诡计（全手牌随机化）、脑雾（用卡醉意需求+20）、限制（只能用 1 种卡）、宿醉（随机手牌变烂醉）、障眼洗牌（手牌背面朝上）、禁止（随机手牌禁用）
- **概率型**：炼狱七宗罪（特殊酒概率 ×2）

`EventMagnitude` 语义：**假设 A13 仍未定**：未发现消费 EventMagnitude 的算术（结构体里恒为 0）。

## 6. 灵魂系统（字段已证实，叠加规则为假设）

54 灵魂，`AppearOn` 决定出现时机（Win/Lose/探索），`RequiredCoin` 契约价，效果三层：

- `AcquireEffect`（契约即得）：`GrantKeyItems`（钥匙！）、`RankUpSkillItems`/`RankUpTo`（升卡等）、`UnlockDrinks`（解锁酒）
- `PassiveEffect`（常驻）：`AlcoholMaxBonus`、`FreeChangeCountBonus`、`HandLimitBonus`——**假设 A14 仍未定**（灵魂系统不在本批 GA 蓝图内）
- `NextRoundEffect`（仅下一轮）：`RequiredAlcoholOffset`、`DrawSkillItemCount/Candidates`、`AlcoholMaxBonus`、`CoinGainedMultiplier`、`FreeChangeCountBonus`、`SpecialDrinkRateBoosts`
- `AppearCondition`：等级/胜场/前置灵魂/特殊酒解锁数门槛；`bGuaranteedWhenAvailable` 必出现；`FixedSpotCandidates` 固定槽位

**假设 A15 部分证实**：奖励 3 候选证实（ChoiseSkillItem `SkillItem Options[0..2]` 3 选 1，§2.10）；但加权抽取在 native，且灵魂酒吧的 3 候选抽选是否同一机制未直接证实。

## 7. 经济与奖励（字节码裁决后）

- 硬币来源：①胜利 `CalcVictoryCoinReward()` native 一次算（§2.10）；②Accept 上桌时 `CalcDrinkDeckBonus` 按桌面构成发硬币（§2.2）；③规则双倍/三倍加成。**A16 公式证伪风险高，占位保留**。
- 重掷费用：native `GetCoinChangeFamRuleCost(RerollCount)` 递增曲线（§2.2）；关卡 RerollCostBase 数据已证实。
- 换规则费用：`PayFamRuleChangeCost`/`GetFamRuleChangeCost` native（§2.7）。
- 诡计税：`GetTrickUseCoinCost()` native——**A17 税率 10 无证据，维持占位**。
- 灵魂契约价：`RequiredCoin`（数据已证实）。

## 8. 结局与胜负

- 玩家爆杯 → BustPlayer → 失败（可重试，结局 T_ENDING_010 类）
- 双方爆杯 → BustBoth → 平手（T_ENDING_000）
- 酒保爆杯 → BustBartender → 胜利 + 奖励 + 继续/离开选择——**A18 部分证实（字节码）**：继续喝 = Ending ID 6、离开 = Ending ID 5（WB_Ending_Kari 参数）；BustBoth/GameOver 链存在；其余结局解锁点（T_ENDING_020/100 等）**仍未定**，后续按 DA_StaffRoll/EndingCall 校准。

## 9. 明确不实现（本期范围外）

- CS_* 剧情脚本、台词、演出、flipbook 动画、BGM 切换逻辑（数据已有，表现层后接）
- 探索模式（SearchMode）交互点/搜索次数机制（MaxSearchAvailableCount 已知，流程未证实；跨场醉意规则已证实见 §2.9）
- 酒保 AI 真实决策（已证实原作即均匀随机，§2.1——实现同样用均匀随机，无需 AI）
- NegaPulse 演出细节（native 驱动，reverse §28 已破解触发门+演出数学；2D 适配屏幕暗脉冲 overlay 已实现于表现层近似并标注；TP 加倍不存在 —— §2.8）

## 10. 实施路线（v2.1 矫正计划）

基于字节码裁决，矫正方向（优先级从高到低）：

1. **TS 参考实现矫正** `app/src/engine2/`：
   - 桌面 6 杯制 → **3 杯制**（§2.2/§2.5），开局 3 杯、每轮补 3 杯、回收随机插回牌堆
   - Cheer 同时结算 → **先梵后玩家**顺序结算（§2.4），含间隔演出计时与 bBusted OR 同步
   - 每轮掷硬币 → **开局一次骰子 + ping-pong 交替选杯**（§2.1）
   - 主动抽牌 → **被动收集 + 超限强制弃牌**（§2.6）
   - 规则拒绝 → **Accept/付费 Change 两键**（§2.7）
   - 出牌循环 → **一回合多卡 + ForceMoveToSelectGlass/自毁终止**（§2.3）
   - 新增：TP 满 3 胜利结算 3 选 1（§2.8）、Accept 上桌 CalcDrinkDeckBonus 占位钩子（§2.2）、跨场醉意规则（§2.9）、post-win 50/50 恢复硬币事件（§2.10）
   - 所有 native 黑盒（§11）~~以可配置占位函数实现~~ → **2026-12-12 第二轮逆向后：已按反汇编公式实现并注释引用 reverse §N**（重掷费用/胜利硬币/诡计税/桌面奖励/抽卡轮盘赌+衰减/手牌上限等级表/连携概率/换规则条目价/用卡原因码链）
2. **Swift 移植** `native/Sources/GameCore2/`：对齐矫正后 TS，XCTest 复刻，CI 验证
3. **UI 调整**：桌面 3 杯布局、梵先喝的结果展示顺序、弃牌模式 UI、规则提案两键 UI
4. 每条的实现状态（已证实/假设/native 黑盒）在代码注释中引用本文件条目号（如 `// spec §2.4 Cheer 顺序`）

## 11. native 黑盒清单

> **2026-12-12 逆向更新（第二轮）**：**13 项函数已逆向，11 项清单实质清空 9 项**，详见 `app/docs/native-functions-reverse.md`。关键裁决：
> - **#1 Drink() 已破解**：醉意 `max(0, 旧+增量)` 无 clamp；bBusted = `醉意>=上限`（>=，非>）且无封印标志；TP 上限 3 证实；醉态阶段阈值 0.2/0.6；返回 false=爆杯。**effects 多态分发区段已破解（reverse §29 第四轮✅🟡）：统一 int→int 变换器模式 —— 未消耗杯逐个变换后最大值聚合（只增不减，非叠加！🟡 实机验证待做）；已消耗杯串联覆盖；clamp(-99,+99) + 负值归零；Multiplier 不进链（蓝图层 baked 进整数底数）。核心类语义表（OffsetAlcoholResult ±Value / ReduceAlcoholResultRandom 概率减免 / FixGlassAlchool 定值覆盖 / MultiplyCoin 金币乘区对称乘除不进醉意链）见 reverse §29。**
> - **#2 胜利硬币已破解**：`floor(coinMult × (双方醉意和 + min(5, X)))`；**A16 正式证伪**。
> - **#3 重掷费用已破解**：`floor(mult1 × mult2 × max(0, rerollCount − freeN) × RerollCostBase)`，**线性**；**A1 裁决：L1 base=0 恒免费**；免费次数兜底默认 10。
> - **#4 CalcDrinkDeckBonus 已破解（第二轮翻盘，第一轮"蓝图函数"结论作废）**：`Sum = Σ杯酒精 + 5×特殊杯数`；同酒精值杯数×2≥总杯数 → **×1.5**，全部相同 → **×2**（不叠加）；再 floor ×双乘区。**是 native（0x4de9e50），VM thunk 只是 BlueprintNativeEvent 前菜**。
> - **#5 规则加权+连携已破解**：权重 = `entryWeight × scalingMult`（FamAlcoholHalfDouble=半醉以上×2）；**连携概率 = `FamSkillComboBaseChance(L2=0.4) × 梵醉意比例`**，与均匀随机比较触发，触发后从 combos 加权抽。
> - **#6 换规则费用已破解**：`floor(条目自带ChangeCost(DA 50-350) × 双乘区)`，**换的次数越多越贵**（计数 [+0x678] 递增），支付后立即重抽建议。
> - **#7 CanUseTrick 已破解**：8 个失败原因码链（null/已消耗/封印/冷却/醉意rank门槛/梵比玩家醉/限定卡种/诡计税付不起）；rank 门槛 = `RankRequiredAlcohol` 4 档表，**负值档位 = 相对 alcoholMax 回退**（DA_SkillItemV2_0009 `[-4,-3,-2,-1]` 实证）；诡计税 `用卡数>0 ? floor(coinMult × taxBase × 已用卡数) : 0` **递增税制，A17 证伪**。
> - **#8 抽卡已全破解**：轮盘赌加权 + **A4 裁决为真：每多一张同名卡在手权重 ×0.7^张数**（pow 底数 clamp [0.01,1]，DA HandCountDrawDecay=0.7 吻合）；**A10 裁决：手牌上限 = 等级表 HandLimit（L1=2, L2-5=3, L6-10=4, L11+=5）+ 加成，满手新卡静默丢弃**（AllowOverLimit 参数可绕过）。
> - **#9 自毁已半破解**：闸门 = 自毁卡对象存在 + 计数耗尽（对照 `SelfDestructUseCount=3`，精确字段归属 🟡）。
> - **#11 终杯封印已半破解**：`IsFamDefeatSealedOnCheer` = 读 status[+0x121] 封印位；Update 中有 **`cmp 计数, 4` 常量**（第4杯语义）直读，但计数偏移解读存在矛盾 🟡。
> - **#10 NegaPulseSubsystem 已破解（reverse §28 第四轮✅🟡）**：触发门 = 启用 && alcoholSum ≥ MinAlcohol=5；演出为纯材质后期效果（三轨道涟漪包络 attack 0.435/hold 0.07/release 0.835，几何衰减权重 0.3）；**TP 加倍机制不存在（证伪）**；双倍规则 tag 是隐藏演出开关。
>
> 原表保留如下（状态以上述更新为准）：

以下 11 个函数为 C++ native 实现，字节码不可见，是剩余不确定性的全部来源。精确化路径：**反编译 C++（DLL/EXE 逆向）或实机运行实测**。

| # | 函数 | 挡住的未知数 |
|---|---|---|
| 1 | `DrinkerStatus.Drink(drinks, effects)` | 醉意累积精确算法、bBusted 判定、TP 累加、玩家结算时对梵的补判 |
| 2 | `BCS_MainGameSubsystem.CalcVictoryCoinReward()` | 胜利硬币公式（A16） |
| 3 | `GetCoinChangeFamRuleCost(rerollCount)` | 重掷费用递增曲线 + 免费次数（A1、FreeChangeCountBonus） |
| 4 | `CalcDrinkDeckBonus(...)` | 上桌桌面构成奖励公式（特殊酒/同度数因子权重） |
| 5 | `SelectRandomFamSkillItem()` / `GetSuggestedFamSkillPartnerID()` | 规则加权抽取与连携概率（FamSkillComboBaseChance 消费点） |
| 6 | `GetFamRuleChangeCost()` / `PayFamRuleChangeCost()` | 换规则费用公式 |
| 7 | `CanUseTrick()` / `NotifyTrickUsed()` / `GetTrickUseCoinCost()` | 用卡条件细节、诡计税税率（A17）、rank 阈值判定（A9 疑似所在） |
| 8 | `GetAdditionalSkillRandom()` | 酒后抽卡权重、RandomDrawRate/HandCountDrawDecay 衰减（A4）、手牌上限数值（A10 疑似相关） |
| 9 | `IsTrickOveruseSelfDestructPending()` | 自毁计数与"烧毁"语义（A11 精确化） |
| 10 | `BCS_NegaPulseSubsystem` | ~~梵诡演出逻辑与 TP 进度加倍~~ **已破解：纯视觉演出，TP 加倍不存在（reverse §28 证伪）** |
| 11 | `UpdateFamDefeatSealedOnCheer()` / `IsFamDefeatSealedOnCheer()` | 终杯宣告封印判定的精确条件 |

## 附：假设裁决总表（2026-12-12 第二轮 native 逆向）

> **2026-12-12 引擎落实更新**：本表中标记「证实/裁决」的公式已全部落实到 TS（app/src/engine2/）与 Swift（GameCore2）双端实现，
> 代码注释以 reverse §N 引用证据链。仍为 🟡 的语义在代码中保持保守实现并标注，见各函数注释。

| 假设 | 裁决 | 真相/挡路 |
|---|---|---|
| A1 L1 重掷免费/费用0 | **证实（免费）** | `floor(mult×max(0,count−freeN)×RerollCostBase)`，L1 base=0 → 乘法归零恒免费，无需特判 |
| A2 酒保随机选杯 | **证实（均匀随机）** | `RandomIntegerInRange(0, len-1)`，无权重 |
| A3 双方同时结算 | **证伪** | 先梵后玩家，间隔演出计时；玩家结算 OR 进梵 bBusted（§2.4） |
| A4 RandomDrawRate 加权+0.7 衰减 | **证实（精确化）** | 轮盘赌加权；**每多一张同名卡在手，权重 ×0.7^张数**（pow 底数 clamp[0.01,1]，反汇编直读+DA 交叉验证） |
| A5 可接受或免费拒绝 | **证伪** | 只有 Accept/付费 Change 两键，无免费拒绝（§2.7） |
| A6 每轮掷硬币定先手 | **证伪** | 骰子 1-6 ≥4 玩家先，仅开局掷一次；之后 ping-pong 交替（§2.1） |
| A7 模板发满 6 杯+每轮补 3 杯 | **部分证实** | 桌面 3 杯制+每轮补 3 杯证实；开局也仅 3 杯，模板语义存疑需复核（§3） |
| A8 TP 累积触发梵诡 | **证实（精确化）** | 满 3 → ChoiseSkillItem 清零+免费 3 选 1；**TP clamp 0..3 反汇编直读**，累加在 native Drink()（§2.8） |
| A9 rank 由当前醉意阈值解锁 | **证实（精确化）** | CanUseTrick 内 4 档 `RankRequiredAlcohol` 表判定；**负值档 = 相对 alcoholMax 回退**（如 [-4,-3,-2,-1]）；乘区 round-half-up，三个修饰字段语义 🟡 |
| A10 手牌上限 4 | **证伪/精确化** | **上限 = 玩家等级表 HandLimit：L1=2, L2-5=3, L6-10=4, L11+=5**（DT_PlayerLevelStatus 交叉验证）+ 灵魂加成；满手新卡**静默丢弃**，AllowOverLimit 可绕过 |
| A11 连用 3 次自毁 | **部分证实** | pending 闸门 = 自毁卡对象存在 + 计数耗尽（`SelfDestructUseCount=3` 佐证方向）；精确字段归属 🟡 待实机 |
| A12 规则效果持续一轮 | 仍未定 | native `ApplyFamSkill` 黑盒（本轮未列入攻关，映射已就位） |
| A13 EventMagnitude 为倍率 | 仍未定 | 无消费算术，结构体恒为 0 |
| A14 灵魂被动加法叠加 | **部分证实** | 手牌上限确为"基础+加成"加法结构（`+0x234` + `+0x250`，反汇编直读）；其余灵魂字段未逐个验证 |
| A15 奖励 3 候选加权 | **部分证实** | 3 候选 3 选 1 证实；加权在 native；灵魂酒吧是否同机制未直接证实 |
| A16 胜利硬币 40+lv15+rd10 | **证伪** | 实为 `floor(coinMult × (双方醉意和 + min(5, X)))`，无等级/回合线性项 |
| A17 诡计税每卡 10 | **证伪** | **递增税制**：`floor(coinMult × taxBase × 已用卡数)`，taxBase 来自数据资产（默认1.0），未用卡=0 |
| A18 结局解锁点 | **部分证实** | 继续=Ending 6/离开=Ending 5 证实；其余解锁点未定 |
| —（新增）连携概率机制 | **裁决** | **P(combo) = FamSkillComboBaseChance(L2=0.4) × 梵醉意比例**，触发后 combos 加权抽 |
| —（新增）上桌奖励公式 | **裁决** | `Sum = Σ杯酒精 + 5×特殊杯数`；同酒过半 ×1.5、全同 ×2（不叠加）；floor ×双乘区 |
| —（新增）换规则费用 | **裁决** | 条目自带 `ChangeCost`（DA 50-350）× 双乘区，次数越多越贵，支付后立即重抽建议 |
| —（新增）TP 加倍机制 | **证伪（不存在）** | reverse §28 裁决：TP 全链纯整数加法无任何倍率；双倍规则 tag 是 NegaPulse **演出隐藏**开关（传 0 静默），非数值加倍。原任务书前提误读 |
| —（新增）效果叠加语义 | **裁决（反直觉🟡）** | reverse §29 ✅ 汇编直读：未消耗杯 **max 聚合**（逐个变换仅采纳 newV>running，负向变换恒惰性）；已消耗杯串联覆盖。非直觉叠加，🟡 实机验证待做。引擎默认字面口径，asm.drinkGlassesUseMaxAggregation 可反转 |
| —（新增）Multiplier 消费点 | **裁决** | reverse §29：EffectToDrink.Multiplier 不由 Drink() 变换链消费 —— GA 蓝图层 baked 进 DrinkData.Alcohol 整数底数，native 侧无醉意浮点乘 |
