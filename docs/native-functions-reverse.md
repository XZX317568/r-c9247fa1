# Native 黑盒函数逆向报告（静态反编译）

> 日期：2026-12-12 · 方法：**纯静态 PE 逆向**（无需 Ghidra/运行游戏）
> exe：`PUKEY_GODDESS_SHOT_TRICK-Win64-Shipping.exe`（UE5.8 Shipping，无壳，imageBase 0x140000000）
> 工具链：`reverse/`（node + capstone-wasm 自建管线）
>
> **方法说明（可复现）**：UE5 UHT 生成的 `FNativeFunctionLookup` 数组在 .rdata 中以 `(UTF-8 函名字符串指针, .text 指针)` 交替排列。全 exe 共提取 **25245 个** 函数名→thunk 映射（`reverse/groups.txt`）。每个类出现两份数组：第一份指向"延迟注册 thunk"（不是实现），第二份指向真正的 **exec thunk**（UHT 生成胶水：从 FFrame 读参数 → 调实现 → 写返回值）。实现本体 = thunk 中**最后一个正偏移 call**（紧随 `mov [rsi], eax` 返回值写出之前）。工具：`reverse/arrays.js`（提取映射）、`reverse/dump_impl.js`（反汇编+rip标注）。
> **置信度约定**：✅完全确定（汇编直读） / 🟡大概率（语义推断，对象字段名未知） / ❓猜测。

---

## 1. `DrinkerStatus.Drink(drinks, effects)` —— impl rva `0x4da7560` ✅🟡

> 1130 行汇编，史上最大单函数。核心数学已解出；效果(effects)遍历部分为对象多态调用，未能完全符号化。

### 已确定的核心流程（顺序严格按此）

```
输入：drinks TArray（杯对象数组）、effects TArray（效果对象数组）
r13d = 本回合醉意增量 Σ（drink sum，蓝图已 trunc 好传入？见下注）
rsi  = DrinkerStatus this
```

**醉意累积（✅ 汇编直读，rva 0x4da7d5a 起）**：
```
AlcoholBefore        = this[+0x128] = this[+0x124]        // 备份旧醉意
this[+0x124] = max(0, AlcoholBefore + r13d)              // 新醉意 = max(0, 旧+增量)，无上限clamp
ratio = AlcoholMax > 0 ? min(1.0f, (float)current / (float)AlcoholMax) : 见下
this[+0x130] = ratio                                      // 醉意比例缓存
// 醉态阶段字节 this[+0x1a0]:
if (ratio > 0.6f)        this[+0x1a0] = 2                 // 重度
else if (ratio > 0.2f)   this[+0x1a0] = 1                 // 轻度
else                     this[+0x1a0] = 0                 // 清醒
（AlcoholMax<=0 时 ratio=0 → 阶段 0）
```
- `[+0x124]` = 当前醉意 int32，`[+0x128]` = 上次醉意，`[+0x12c]` = 醉意上限 int32，`[+0x130]` = 比例 float，`[+0x1a0]` = 醉态阶段 byte(0/1/2)
- 🟡 字段名推断：`0.2/0.6` 两个阈值**完全确定**（f32 常量直读）

**特殊酒标志（✅）**：
```
this[+0x1a1] = (r13d >= 5) ? 1 : 0   // "烈酒回合"标志：增量≥5 置位（对应强度动画阈值 4 的另一判定？待对照）
```

**TP 累加（✅🟡，对应 §2.8 满 3 触发）**：
```
if (r13d > 0):
    this[+0x19c] += r13d              // 累计醉意计数器（TP 源？）
    call helper1(this, r13d)          // rva 0x4da7270 —— 内部未解（可能是 Notify/事件分发）
    call helper2(this, r13d)          // rva 0x4da70a0 —— 内部未解
if (!sealed):                          // gameplay tag 检查（函数 0x144d9a320 返回）
    tp = min(3, max(0, this[+0x198] + [rbp-0x35]))   // [rbp-0x35]=另一计数（效果注入的TP增量?）
    this[+0x198] = tp                 // ✅ TP clamp 0..3 —— A8 "满3触发" 的 3 在此证实
```
- ✅ **TP 上限 = 3 确认**（`mov eax,3; cmovl` 序列）。`[+0x198]` = TP 计数器。

**bBusted 判定（✅ 核心，rva 0x4da7e9f 起）**：
```
if (byte[rbp+0x7f] == 0):             // 某"封印/无敌"标志未置位（🟡 疑为终杯封印或免爆效果）
    if (this[+0x124] >= this[+0x12c]):        // 当前醉意 >= 上限
        this[+0x120] = 1                     // ← bBusted = true（置位，从不在这里清零）
        → 后续遍历效果对象调用 0x144df1980（🟡 疑为 OnBust 事件广播/移除效果）
    this[+0x121] = 0                         // 另一标志清零（🟡 疑为"本回合新增爆杯"边沿标志或BustHandled）
返回值 al（ret 前）：
    路径A（rbp+0x7f != 0 分支汇合 0x144da7f8a）：[+0x121]=0 …… al=1 返回
    路径B（正常末尾 0x144da7fcc）：al=1 返回
```
- ✅ **`Drink()` 恒返回 1（true）除非早期分支返回 0**——⚠️ 但蓝图语义是 "Drink() 返回 false = 爆杯"。**反直觉发现**：返回值 true/false 的含义需要重新核对！汇编显示爆杯路径（`[+0x120]=1` 之后）最终 `xor al,al`（0x144da7f86）**返回 0/false**；非爆杯路径 `mov al,1`（0x144da7fcc）**返回 true**。即：**返回 false = 爆杯，与规格书 §2.4 一致**（`IsBusted = NOT ret`）。✅ 规格书无需修正。
- ✅ **bBusted 条件精确：`当前醉意 >= 醉意上限` 且 无封印标志**。注意是 `>=`（`cmp/jl` 跳过），不是 `>`。
- ❓ `byte[rbp+0x7f]` 的来源：由 effects 遍历区段（0x4da7c40 起的循环）写入——**effects 数组每个元素调用虚函数 0x144cf4830（`call [rip+…]` 间接），疑为 `effect->CanBust()/IsSealed` 类判定**。这一区段是效果多态分发，单个效果的具体数学在各自效果类里，不在本函数。**这是本任务最大的未解子块**（卡点报告见 §7）。

**杯对象遍历（✅，0x4da7c40 起）**：
```
foreach drink in drinks:  call drink+虚函数 0x144cf4830   // 🟡 疑为 drink->OnConsumed/ApplyEffect
if this[+0x1b0] != 0:      // 历史杯数>0
    遍历 this[+0x1a8] 杯历史数组，按 [rax+0x60]byte/[+0x68]->[+0xa3]byte/[+0xa4]int 分组重排
    （🟡 疑为"同类型酒连喝"统计重排，用于连击/同度数奖励）
```

---

## 2. `BCS_MainGameSubsystem.CalcVictoryCoinReward()` —— impl rva `0x4dea320` ✅🟡

```
rcx = subsystem this
p1 = this[+0xb8];  v1 = (p1 && p1[+0x340]) ? p1[+0x340][+0x124] : 0     // 🟡 玩家侧醉意
p2 = this[+0xb0];  v2 = (p2 && p2[+0x340]) ? p2[+0x340][+0x124] : 0     // 🟡 梵侧醉意
   （[+0x124] 与 DrinkerStatus 当前醉意偏移一致 —— 两侧的当前醉意/或最终醉意）
mult_raw = virtcall(this) → obj → obj[+0x54]    // 🟡 游戏倍率（疑为 level/难度 coin multiplier）
mult = max(0, mult_raw)
base = (v1 + v2) * mult                            // ✅ imul 整数乘
if virtcall2(this) != 0:                           // 🟡 疑为 HasLevelData/是否胜利
    bonus_count = (this[+0x2d0]) ? max(0, this[+0x2d0][+0xd0]) : 5
        // 🟡 [+0x2d0] 疑为当前回合/剩余资源对象，[+0xd0] 疑为剩余回合数或连击；缺失时默认 5
else:
    bonus_count = 5                                // ✅ 无对象时按 5 计
bonus_count = min(bonus_count, 5)                  // ✅ cmovl 上限 5
total = base + bonus_count * mult                  // ✅
reward = min(floor((double)total), 2147483647.0), 再 max(0) → int   // ✅ roundpd mode1 = floor
```

**伪代码**：
```
victoryCoins = floor( (drunkPlayer + drunkFam) * coinMult
                      + min(5, remainingCount) * coinMult )
             = floor( coinMult * (drunkPlayer + drunkFam + min(5, X)) )
```
- ✅ 结构确定：**胜利硬币 = floor(倍率 × (双方醉意和 + min(5, 某计数)))**。
- 🟡 倍率与"某计数"的语义待对照数据资产（`coinMult` 疑为关卡 CoinRewardMultiplier；X 疑为剩余回合/酒杯数，默认 5 上限 5）。
- ❌ **A16（40+lv15+rd10）正式证伪**：根本不是等级/回合线性公式。

---

## 3. `BCS_MainGameSubsystem.GetCoinChangeFamRuleCost(rerollCount)` —— impl rva `0x4dedca0` ✅

```
rerollCount = max(0, edx_in)
base  = this[+0x37c]                        // ✅ RerollCostBase（关卡数据 20/30/40/50 落点）
// 回合内缓存：this[+0x66c]=已缓存base, [+0x670]=已缓存rerollCount（用于检测 base 是否被覆写，如 L5 round11）
if cached_base != base: 重置缓存
freeN = max(0, virtcall_chain())             // 🟡 免费重掷次数（FreeChangeCountBonus 落点！）
     // 链路：GameState 类对象 [+0x274]+1 或默认 1；再经 virtcall 0x144de3be0 取值，失败默认 0xa(10)
mult1 = finite_or_1(this[+0x39c] float)      // 🟡 费用乘区1（疑为难度/规则修正）
mult2 = finite_or_1(levelObj[+0x14] float)   // 🟡 费用乘区2（疑为关卡费用倍率）
count = max(0, max(0, rerollCount - freeN) ) // ✅ 减免费次数
raw   = max(0, count * base)                 // ✅ 整数乘
cost  = floor( (double)raw * (double)mult2_f32 * (double)mult1_f32 )   // ✅ 公共收尾函数 0x144de9d90
clamp 0..2147483647
```

**伪代码**：
```
rerollCost = floor( mult1 * mult2 * max(0, rerollCount - freeChangeCount) * RerollCostBase )
```
- ✅ **线性递增曲线证实**（不是指数/平方）：第 n 次重掷费用 = base × max(0, n − freeN)，再乘两个浮点修正（默认各 1.0f）。
- ✅ **A1 裁决**：L1 `RerollCostBase=0` → `count*0 = 0` → **L1 重掷恒免费**（无需特判，乘法自然归零）。A1 可按"免费"实现。
- ✅ **FreeChangeCountBonus 消费点确认**：在 native 内部从 GameState 类对象 `[+0x274]` 读取（+1 偏移语义🟡：该字段可能是"已用免费次数"而 freeN=总数−已用，也可能是轮次计数；建议实机验证一次）。**注意兜底默认 10**——对象缺失时免费 10 次，说明免费次数是"慷慨"语义。
- ✅ 收尾函数 `finite_or_1`：**乘区 float 若为非有限数或 <0 则按 1.0f 计**（`comiss`+`jae`+替换逻辑），且 floor + int32 clamp。

---

## 4. `BCS_MainGameSubsystem.GetTrickUseCoinCost()` —— impl rva `0x4deebe0` ✅🟡

```
base = (chain obj) ? obj[+0x1c] float : (float)0x3f870a3d_3f800000低32位
      // ⚠️ 默认值读取的是一对打包 float 的低 4 字节 = 1.0f（0x3f800000），高 4 字节 0x3f870a3d≈1.055f 属于下一个字段
      // ✅ 默认 base = 1.0f
count = this[+0x484] int                    // 🟡 诡计税计数（本回合/本场已用卡数）
if count <= 0: return 0                     // ✅ 没用过卡 → 税 0
mult = this[+0x39c] float                   // 🟡 同一费用乘区（与重掷共用）
cost = floor( finite_or_1(mult) * finite_or_1(base) * count )   // 同一收尾函数
```

**伪代码**：
```
trickTax = trickUseCount > 0 ? floor( coinMult * trickTaxBase * trickUseCount ) : 0
```
- ✅ **A17"每卡固定 10"证伪**：税 = base × **已用卡数**（递增税制！），base 来自数据资产（默认 1.0），再乘通用费用乘区。
- 🟡 `trickTaxBase`（obj+0x1c）具体资产字段待对照 DA 数据（很可能是 TrickUseCoinCostBase 之类，建议查 parsed_assets）。

---

## 5. `BCS_MainGameSubsystem.GetAdditionalSkillRandom(drink)` —— impl rva `0x4dc0710` ✅🟡

```
权重表构建（✅ 直读）：
  foreach entry in drink.AdditionalSkills TArray（[+0x90] 头指针 / [+0x98] 数量，元素 16 字节）:
      if entry.skill 非空:
          weight = virtcall(entry.skillObj, max(0, entry[+8] int))   // call 0x144dcd180 —— 🟡 权重可能经效果/手牌数修正！
          累积 totalWeight += weight；数组追加 (skill, weight)
抽取（✅）：
  if totalWeight <= 0:
      idx = floor(rand15() / 32768 * count)  clamp ≤ count-1    // 均匀随机兜底
      return skills[idx]
  else:
      r = rand15() / 32768 * totalWeight                          // rand15 = 15bit LCG（& 0x7fff，×2^-15）
      遍历累计权重，返回首个 cumWeight >= r 的 skill               // 经典轮盘赌
```
- ✅ **加权随机证实**，`rand = (rand() & 0x7fff) * (1/32768)` 均匀 [0,1)。
- ✅ **A4 部分裁决**：`RandomDrawRate`/`HandCountDrawDecay` **字段在本函数内无直接消费痕迹**；但权重经 `call 0x144dcd180` 修正（参数=技能对象+权重原值）。该 helper 已破解，见 §9——**A4 手牌衰减正式裁决为真**。
- ✅ **手牌上限 A10 已解**：在 `AddCurrentSkillItemAllowOverLimit`，见 §10。

---

## 6. `CalcDrinkDeckBonus(...)` —— thunk rva `0x4d1b590` ❌ 卡点
## 6. `CalcDrinkDeckBonus(...)` —— impl rva `0x4de9e50` ✅ 第二轮推翻第一轮的误判

**修正第一轮的错误结论**：第一轮看到 thunk `0x4d1b590` 是 VM 字节码分发器，判定"不是 native"。**错误**。第二轮验证：
1. 用 BytecodeDumper 补 dump 了全部 267 个 `Bacchus/Gameplay/MainGame` 包 + 全库扫 `Subsystem` 过滤器 → **不存在任何 subsystem 蓝图资产**；唯一调用方 `GA_MainGameState_PlayDrinkToBoard` 的字节码里 `CallFunction` 目标明确为 `Class'BCS_MainGameSubsystem:CalcDrinkDeckBonus'`（`/Script/Bacchus` native）。
2. 第二个 thunk 候选 `0x4d01940` 的实现 `0x4de9e50` 就是真正的 native 本体。**BlueprintNativeEvent 无蓝图覆盖时走 _Implementation，VM thunk 只是前菜。**

### 已破解的完整公式（✅ 汇编直读）

```
签名：CalcDrinkDeckBonus(&outSumAlcohol rdx, &outSpecialCount r8, &outSameAlcoholCount r9, &outBonusResult stack)
遍历 this[+0xc8] 酒数组（[+0xd0] 数量）：
  outSumAlcohol  += drink[+0x4c]          // 每杯酒精量
  if drink[+0x48] != 0:                   // bSpecial 标志
      outSpecialCount += 1
  TSet<int> 统计同一酒精值出现次数 → outSameAlcoholCount = max(各杯数)（cmovl 取大）

// 核心加成（rva 0x144dea14f 起，全是直读常量）：
v = outSumAlcohol + outSpecialCount * 5    // ✅ 特殊杯每杯 +5 当量酒精
switch typeProb(1/*scaling*/, outSameAlcoholCount, drinkCount):
    case 0:   ratio = 0
    case 1:   ratio = clamp01(outSameAlcoholCount / drinkCount)
    case 2:   ratio = 2.0 if outSameAlcoholCount*2 >= drinkCount else 0
if ratio == 2:   v = trunc(v * 1.5)        // ✅ "同酒过半" ×1.5（恰好2倍计数占比的档位）
if ratio == 3:   v = v * 2                 // ✅ "全同酒" ×2（v>0 才保留，否则0）
if v > 0:
    v = floor(v * finite_or_1(this[+0x398]) * finite_or_1(this[+0x3a0]))   // ✅ 双浮点乘区，<0或非有限→1.0
    clamp 0..int32max
outBonusResult = v
```
（汇编细节注意：`cmp eax,2 / jne` 的 eax 实为 typeProb 的整型返回槽，typeProb 用 jump table：`case2` 条件成立时 xmm0=2.0f → int 槽=2；`case2` 条件不成立/其他 → 0；`case1` 比值>0.999…时槽=3 的推断存疑 🟡 —— ×2 分支实际触发条件为 `ratio槽==3`，与"outSame==count 全同"对应，证据强度 🟡，×1.5 分支 `槽==2` ✅）

- ✅ **SumAlcohol = Σ杯酒精 + 5×特殊杯数**，而非简单 Σ——修正规格书。
- ✅ 同酒加成两档：**同酒精值杯数×2 ≥ 总杯数 → ×1.5；全部相同 → ×2**（阶梯，不累乘：×2 分支直接覆盖不叠加 ×1.5，因为 jump table 只有一个槽值）。
- ✅ `typeProb(cl, n, total)` 是全局共享 helper（rva `0x144dea2b0`）：`cl=0→0`；`cl=1→clamp01(n/total)`；`cl=2→(2n ≥ total) ? 2.0 : 0`。它在 `CalcVictoryCoinReward`（0x144dea320 开头内联同型）和 fam 规则选择里复用。

---

## 9. 权重修正 helper `0x144dcd180`（A4 裁决） ✅

```
输入：rcx=skillObj, edx=entryWeight, r8=&手牌数组
edx = max(0, edx)
v0 = skillObj[+0x80] float            // = HandCountDrawDecay（DA 实测 0.7）✅ 交叉验证吻合
if v0 >= 1.0: return (float)edx       // 不衰减
if edx <= 0:  return 0
dups = 手牌数组中 UClass[+0x34] == skillObj[+0x34] 的个数   // 同类卡在手数量
if dups == 0: return (float)edx
return (float)edx * pow( max(0.01, min(1.0, v0)), (float)dups )
```
- ✅ **A4 正式裁决**：每多一张同名卡在手，抽中权重乘 `HandCountDrawDecay`（DA 值 0.7）。`pow` 底数 clamp [0.01, 1.0]。
- ✅ `RandomDrawRate`（70/20/10 等整数）是**牌组抽取**权重，与此处**追加技能**权重是两套系统；`+0x80` 浮点与 DA 的 `HandCountDrawDecay: 0.7` 唯一吻合（0.7 在 DA 里只此一处出现）。
- ⚠️ 细节：权重修正对**追加技能表**生效；基础抽卡的 RandomDrawRate 消费点在牌组构建（未逆，不在本次清单）。

## 10. `AddCurrentSkillItemAllowOverLimit` —— impl rva `0x4e026a0`（A10 裁决） ✅

```
if allowOverLimit (r8b) == 0:               // 普通加牌
    cap = max(0, max(0, this[+0x234]) + max(0, bonusObj[+0x250]))   // 上限 + 加成
    slots = cap - max(0, this[+0x308])      // 减去当前手牌数（[+0x308]=手牌数组计数）
    if slots <= 0: return                   // ✅ 满手不加牌（静默丢弃）
if allowOverLimit != 0: 跳过上限检查直接加   // ✅ 这就是"允许超上限"参数语义
加牌路径（共用）：构造技能对象 → 追加到 this[+0x300] TArray → 广播两个事件（+0xb0/+0x178 multicast）
```
- ✅ **A10 裁决**：手牌上限 = `this[+0x234]`（玩家等级表 `HandLimit`：**等级1=2, 2-5=3, 6-10=4, 11+=5**——DT_PlayerLevelStatus 交叉验证 ✅）+ 效果加成（`+0x250`），满手后新抽技能**直接丢弃不入牌**（除非走 AllowOverLimit 路径）。
- 🟡 丢弃时是否进入"选牌弃置"交互（WB_Cards EnterDiscardMode）不在本函数；本函数语义是静默失败。规格书若写"溢出进入弃牌选择"需以实机/蓝图验证为准。

## 11. `CanUseTrick` —— impl rva `0x4dea6f0` ✅🟡

```
签名：CanUseTrick(this=Subsystem, trickObj rdx, &outReason r8) -> al 可用?
按顺序检查（outReason 字节值 = 失败原因码）：
 1. trick == null                → reason=1
 2. trick[+0xa1] != 0             → reason=2   🟡（疑为 bUsed/bConsumed 已消耗）
 3. trick[+0x130] != 0            → reason=7   🟡（疑为 bSealed 被封印）
 4. trick[+0xa2] != 0 且 call 0x144debdf0 高32位!=0 → reason=8  🟡（疑为冷却/次数）
 5. rank/醉意门槛（见下）          → reason=3   ✅
 6. this[+0x478]!=0 且 fam醉意[+0x124] < player醉意 → reason=4  🟡（"需梵比玩家更醉"型条件）
 7. this[+0x480]!=0 且 this[+0x48c]!=-1 且 trick[+0x34]!=this[+0x48c] → reason=5  🟡（限定卡种）
 8. 费用：coinAvail = coinObj[+0x238] - this[+0x568];
          coinAvail < GetTrickUseCoinCost() → reason=6   ✅ 诡计税付不起
 全过 → reason=0, return 1
```
**rank/醉意门槛细节（✅ 核心）**：
```
helper 0x144dccf20(trickObj, &out4ints, playerAlcoholMax):
    n = max(0, RankRequiredAlcohol数量 - 1)        // DA: 4个阈值 → n=3
    base = RankRequiredAlcohol[n]                   // = 最高档(rank4)阈值
    if trick[+0xa0]==1(🟡RankRequiredAlcoholMode): base = max(0, base + alcoholMax)
        // ✅ 交叉验证：DA_SkillItemV2_0009 的阈值是 [-4,-3,-2,-1] 且带 RankRequiredAlcoholMode 字段！
        //    "负值 = 相对 alcoholMax 的回溯量" 完美解释 max(0, threshold+alcoholMax) —— A9 核心机制裁决
    其余档 out[1..3] 同法、链式取 min/max 单调化
helper2 0x144dcbce0(subsystem, trickObj) → r9d  🟡（疑为 rank 加成/惩罚修正，未展开）
required = helper3 0x144dee900(base, mult=this[+0x47c], this[+0x488], r9d):
    x = (-0.5 - 2*mult*base)  trunc→int;  sar 1   // = round(base*mult)（round-half-up 的编译器惯用法）
    required = this[+0x488] - round(base*mult)    🟡（[+0x488] 疑为当前回合数/进度基数）
    if r9d != 0: required = max(0, this[+0x488] + r9d)   // r9d 非零时改用加成式 —— 语义未定 ❓
判定：playerAlcohol >= required 才通过
```
- 🟡 **A9 部分裁决**：醉意门槛确实是"阈值表[+可选 alcoholMax 偏移] × 系数再与基数结算"的结构，但 `[+0x488]`/`[+0x47c]`/`r9d` 三个量的语义未完全钉死。**诚实标注：round-half-up 与加减方向已直读，字段含义待实机对照。**
- ✅ 费用检查存在且复用 `GetTrickUseCoinCost`（§4 递增税制闭环）。

## 12. `IsTrickOveruseSelfDestructPending` —— impl rva `0x4def890` 🟡

```
链式取 GameInstance → playerDrinker[+0x340]，读 edi = playerStatus[+0x12c]  // = alcoholMax？
if virtcall 0x14447f650() 返回 true → false        🟡（疑为 hard mode / 教程判定）
rbx = obj at rsi+0x9e8 → virtcall 0x144e008f0
if playerStatus存在 && rbx && rbx[+0x240]!=0 && edi <= 0 → return true
```
- 🟡 **语义推断**：`rbx[+0x240]` 疑为自毁卡对象（`SelfDestructTrick` DA 引用落点）；条件链里 `edi<=0` 若真是 alcoholMax<=0 不合常理——**更可能是"自毁剩余使用次数"类计数**（对照 DA_MainGameRule `SelfDestructUseCount=3`：疑为 3 - 已用次数）。**诚实标注：字段归属未确证，建议实机验证一次。**
- ✅ 结构确定：这是一个"自毁待命"布尔闸门，由"对象存在 + 计数耗尽"联合决定。

## 13. `SelectRandomFamSkillItem` / 梵规则选择核心 helper `0x144df3290` ✅🟡（连携概率裁决）

```
SelectRandomFamSkillItem impl 0x4df3be0（薄壳）：缓存失效检测（[+0x6b4] != [+0x37c] RerollCostBase 时重建）→
调核心 0x144df3290(&outRuleObj, &outIsCombo byte, &outRuleIdx)

核心 helper 0x144df3290（✅ 主要流程）：
  famAlcohol = fam[+0x340][+0x124], famMax = [+0x12c]
  foreach FamSkillItems 条目（56字节）:
      if entry[+0x28] weight float <= 0: skip
      if !ruleAvail(entry, famAlcohol, famMax): skip
         // ruleAvail 0x144dcad60（✅）：嵌套检查 + 双阈值：
         //   playerAlcohol*100 >= entryThreshP[+0x150]*playerMax 且
         //   famAlcohol*100   >= entryThreshF*famMax       （即百分比门槛！🟡 [+0x150] 归属待确认）
      mult = typeProb(entry[+0x2c] scalingType, famAlcohol, famMax)
         // ✅ WeightScaling 枚举裁决：None=0 → ×1(实际是case1路径? 见下注)；
         //    FamAlcoholHalfDouble=2 → fam醉意过半时权重×2
         //    ⚠️ case1 是 clamp01(n/total) 比值缩放 —— typeProb 的三个档位与枚举 None/HalfDouble 的映射
         //    不完全对应（枚举只有2个值而helper有3档），case1 疑为第三个未用/未来枚举值，🟡标注
      w = max(0, entry.weight * mult)（非有限→0）
      候选数组追加 (ruleObj, w)
  // ✅ 连携触发判定（完整的！）：
  comboChance = min(1, max(0, levelData[+0x148]))     // = FamSkillComboBaseChance（L2: 0.4）✅ 交叉验证
  drunkRatio  = famMax>0 ? clamp01(famAlcohol/famMax) : 0
  if comboChance * drunkRatio > rand15/32768:          // ✅ 连携概率 = 基础率 × 梵醉意比例！
      从 combos 数组加权抽取（+资格过滤）→ outIsCombo=1
  else:
      从 candidates 加权轮盘赌抽取（与 §5 同款 rand15）
```
- ✅ **连携概率公式裁决：`P(combo) = FamSkillComboBaseChance × famDrunkRatio`，再与 [0,1) 均匀随机比较**。L2 基础率 0.4——梵满醉时 40% 触发连携。
- ✅ 规则权重：`entryWeight × scalingMult`，`scalingMult` 由醉意状态决定（HalfDouble → 半醉以上 ×2）。
- ✅ **A12/A13（规则随机+连携）可以按此实现**。

## 14. `GetSuggestedFamSkillPartnerID` —— impl rva `0x4e67670` ✅

```
链式 GameInstance→0x3049580→0x144d472d0→call 0x144deeb30 取"当前建议规则对象"
if 对象有效（类型检查 0x10200000 位）: return obj[+0x34]   // ✅ SkillItemID 偏移（与 UClass id 不同：+0x34 是技能项 id 字段）
else: return -1
```
- ✅ 极薄：就是"读当前建议规则的 partner 技能 id"。`+0x34` 与 §9 中 UClass 比较用的 `+0x34` 是同一偏移——**技能项的唯一 id 就在 +0x34**（交叉印证，升 ✅）。

## 15. `GetFamRuleChangeCost` / `PayFamRuleChangeCost` —— impl `0x4dee470` / `0x4df0370` ✅🟡

```
GetFamRuleChangeCost（换规则费用，注意与重掷 GetCoinChangeFamRuleCost 是两套！）：
  esi = 当前条目/组合的 ChangeCost（DA 实测：单规则 50-350，combo 200-350；L5 部分 0）✅ 交叉验证
  if esi == -1（无有效目标）: 走缓存/默认路径
  else: cost = floor(esi * mult1[+0x39c] * mult2(levelData[+0x18]))    // 同一收尾函数 0x144de9d90
  特殊路径（[+0x678]+1 计数 × freeN+1 乘法）：疑为"多次换规则递增费"，🟡 未完全确认

PayFamRuleChangeCost：
  cost = GetFamRuleChangeCost()
  if cost > 0: coins[+0x238] = clamp(coins - cost)      // ✅ 扣硬币
  this[+0x678] += 1                                      // ✅ 换规则计数递增（→费用递增闭环）
  重新调 0x144df3290 生成新建议规则/组合 → 写缓存槽 [+0x698]/[+0x6a0]/[+0x6a8]/[+0x6ac]
  返回 cost
```
- ✅ **A11 裁决**：换规则费用 = 条目自带 `ChangeCost` × 双乘区，**换的次数越多越贵**（`[+0x678]` 计数参与，递增细则 🟡）。DA 中 `ChangeCost` 直接写在每条 FamSkillItem/Combo 上——**不是统一常数**，规格书若写统一价需改。
- ✅ 支付后**立即重抽建议**并更新缓存——换规则是"付费刷建议位"机制。

## 16. `IsFamDefeatSealedOnCheer` / `UpdateFamDefeatSealedOnCheer` —— impl `0x4d9a5c0` / `0x4d9a620` 🟡

```
IsFamDefeatSealedOnCheer（✅ 结构极简）：
  return drinkerChain有效 && fam/playerDrinker[+0x340] 存在 && status[+0x121] != 0
  // ✅ status[+0x121] 就是封印标志位 —— 与 Drink() 中"爆杯路径清零 [+0x121]"互证：
  //    Drink() 在非爆杯路径末尾写 [+0x121]=0 的解读需修正：该字节是"终杯封印"标志，
  //    由 Update 函数在 Cheer 状态下写入，被 Drink 流程清除。🟡 精确时序见下
UpdateFamDefeatSealedOnCheer（🟡 部分）：
  r12d = drinker[+0x19c]（= Drink() 里"累计醉意计数器"同一偏移！）
  call 0x144e093c0 → r14b  🟡（疑为"是否终杯/最后一杯"判定）
  call 0x144e32cc0(r15)    🟡（疑为 Cheer 状态检查）
  条件含 cmp r12d, 4 —— ✅ "第4杯"常量直读！与"终杯"语义吻合（场终第4杯封印）
  写 status 数组 [+0x1a8] 经 0x144d9a410/0x144d9a4d0（flag 增删）
```
- ✅ **终杯封印与"第4杯/累计计数"挂钩**（`cmp r12d,4` 直读）。🟡 但 `+0x19c` 在 Drink() 中是"累计醉意增量和"而非杯数——**两个解读矛盾，诚实标注**：要么 `+0x19c` 实际是"累计杯数/计数"（则 Drink() 中 `+= r13d` 的 r13d 语义需重审），要么 4 是"醉意增量累计"阈值。建议实机各测一次。
- ✅ A15（终杯封印）方向确认存在且由 cheer 状态机维护，精确条件 🟡。

## 17. 第二轮新增交叉验证结论（DA 数据 vs 汇编偏移）

| 汇编偏移/常量 | DA 数据佐证 | 结论 |
|---|---|---|
| `RerollCostBase` 读自关卡对象 | L2/3/4/5 = 20/30/40/50，L1 无此字段（默认0） | ✅ §3 升完全确认，L1 免费机制不变 |
| 手牌上限 `+0x234` | DT_PlayerLevelStatus `HandLimit`: L1=2, L2-5=3, L6-10=4, L11+=5 | ✅ A10 完全确认 |
| decay `+0x80` = 0.7 | DA_SkillItemV2_0002/0003 `HandCountDrawDecay: 0.7`（唯一） | ✅ A4 升完全确认 |
| `RankRequiredAlcohol` 4档 + Mode 负值相对偏移 | DA_SkillItemV2_0009 `[-4,-3,-2,-1]` + `RankRequiredAlcoholMode` | ✅ A9 结构确认（"负值=距上限回退"机制存在） |
| combo base `+0x148` = 0.4 | DA_GameLevel_02 `FamSkillComboBaseChance: 0.4` | ✅ 连携公式确认 |
| 特殊杯 +5 / 同酒 ×1.5 / 全同 ×2 | DA_DrinkDeckPatterns 存在（MainGameRule 4 patterns） | 🟡 档位与 pattern 表对应关系未逐一核对 |
| `SelfDestructUseCount=3` | DA_MainGameRule 直读 | 🟡 与 IsTrickOveruse 的 `<=0` 计数语义吻合方向 |
| NegaPulse `MinAlcohol=5` | DA_NegaPulse 直读 | ✅ 与 Drink() `r13d>=5 → [+0x1a1]` 烈酒标志同源互证 |
| coinMult / 费用乘区 `+0x39c` `+0x398` `+0x3a0` | DA 中无同名直存字段（疑为 hard 修正或动态倍率） | 🟡 保持🟡，默认 1.0 路径已确认 |

## 18. 卡点与未解清单（第二轮更新）

| 项 | 状态 | 说明 |
|---|---|---|
| Drink() effects 多态分发区段 | ❓ | 效果类逐个逆的工作量未投入；核心 bust/TP 数学已在 §1 |
| Drink() `[rbp+0x7f]` 封印标志 | 🟡→✅方向 | 结合 §16：`+0x121` 是终杯封印位，`[rbp+0x7f]` 是其镜像/拷贝的推断加强，未最终确证 |
| CanUseTrick 的 `+0x488`/`+0x47c`/r9d | 🟡 | 公式形状确定，字段语义待定（实机一次可解） |
| WeightScaling case1（比值缩放） | 🟡 | 枚举只有 None/HalfDouble 两值，case1 映射存疑 |
| FamDefeatSealed `+0x19c` 杯数vs醉意 | 🟡 | 两函数解读冲突，需实机 |
| `BCS_NegaPulseSubsystem` TP加倍 | ❌ 未启动 | DA_NegaPulse 演出参数已全部在 parsed_assets；native 部分（TP加倍逻辑）未逆。groups.txt 有全部映射，方法论成熟 |
| typeProb 在 CalcVictoryCoinReward 开头的内联副本 | — | 不影响 §2 结论（那边是 imul 直通，jump table 未参与 victory 公式）|
| GetCoinChangeFamRuleCost 免费次数 `[+0x274]+1` | 🟡 | 维持第一轮判断 |

## 19. 复现指南（更新）

```
cd E:\游戏移植\酒鬼\reverse
node arrays.js                          # 重新提取 25245 个函数映射 → groups.txt
node dump_impl.js <名字> <va十六进制> <长度>   # 反汇编任意函数本体
node batch_impl.js <名字> <thunk1> [thunk2...] # 批量：thunk→自动定位实现→反汇编（第二轮新增）
# thunk rva 从 groups.txt 查；实现本体 = thunk 内最后一个正偏移 call 的目标
# ⚠️ 教训：BlueprintNativeEvent 的 VM thunk 会误判为"蓝图函数"——务必检查第二个 thunk 候选！
# 蓝图侧验证：tools/BytecodeDumper（ReadScriptData=true），filter 用路径前缀如 Bacchus/Gameplay/MainGame
```

**进度总结：11 项黑盒清单，第二轮后状态——**
1. Drink() ✅🟡（核心数学完，效果多态区段开放）
2. CalcVictoryCoinReward ✅
3. GetCoinChangeFamRuleCost ✅
4. GetTrickUseCoinCost ✅
5. GetAdditionalSkillRandom ✅（+权重helper ✅）
6. CalcDrinkDeckBonus ✅（第二轮翻盘）
7. CanUseTrick ✅🟡（新增）
8. AddCurrentSkillItemAllowOverLimit ✅（新增）
9. SelectRandomFamSkillItem+连携 ✅🟡（新增）
10. IsTrickOveruseSelfDestructPending 🟡（新增）
11. FamRuleChangeCost/Pay ✅🟡（新增）
12. FamDefeatSealedOnCheer 🟡（新增）
13. GetSuggestedFamSkillPartnerID ✅（新增）
— 剩余未启动：Drink effects 多态区段（大）、BCS_NegaPulseSubsystem。

---

# 第三轮：成长系统（XP/LP/醉意上限/自毁）2026-12-13

> **方法论修正（重要）**：前两轮用 groups.txt **第一份**数组（延迟注册 thunk）作为入口；本轮确认该数组指向的是注册胶水而非 exec thunk。**第二份数组才是 exec thunk**（FFrame 参数读取 → 尾调用实现）。轮盘：simple getter 的 exec thunk 内联实现（`mov eax,[rcx+off]` 直读），复杂函数的 thunk 末尾 `call`/`jmp` 到 `0x144e0xxxx` 区的实现本体。新工具：`reverse/disasm_raw.js`（任意 rva 直反，`NORET=1` 可跨 early-ret 看全函数）。
> 对象布局（BCS_PlayerProgressSubsystem / 存档数据对象，`this`）关键偏移本轮锁定：
> `+0x234`手牌上限基础 · `+0x238`🟡未名（AddBattleXP clamp 相关） · `+0x23c`醉意上限基础 · `+0x240`醉意上限修正(加算) · `+0x244`LP当前 · `+0x248`LP最大 · `+0x24c`玩家等级 · `+0x250`RawTotalXP · `+0x254`难度XP列选择byte · `+0x258`RunAlcoholConsumed累计 · `+0x264`灵魂容量 · `+0x268`灵魂种类 · `+0x274`挑战模式计数 · `+0x278/+0x27c`初始诡卡数基础+加成 · `+0x2d0`难度/关卡数据对象 · `+0x2d8`玩家等级表(DT_PlayerLevelStatus)引用

## 20. XP/经验系统 ✅（核心公式完全破解）

### 20.1 XP 就是饮酒量，1:1，无任何转换系数

**`AddBattleXP(amount)`**（exec thunk rva `0x4d19ef0` → 参数helper impl `0x4e023f0`）：
```
if amount <= 0: return
this[+0x258] = 0                                        // 清零"本回合增量"缓存（🟡）
this[+0x250] = clamp(this[+0x250] + amount, 0, int32max)  // ✅ RawTotalXP += amount，仅此而已
广播 TotalXP 变化事件（+0x158 multicast）
然后尝试升级：newXP vs 表累计需求（见 20.3）
```
- ✅ **喝酒→XP 无系数、无倍率、无曲线**：CS_Battle_Win 蓝图把「この試合で飲んだ分」（本场喝的酒精总量）原样传进 AddBattleXP，native 只做饱和累加。**难点不在转换而在升级判定与 XP 表。**
- 🟡 `+0x258` 在 `AddRunAlcoholConsumed` 里反而是**累加**（impl `0x4e02960`：`if edx>0: [+0x258]+=edx` 饱和 + dirty 广播）——同一偏移两处语义冲突，可能 AddBattleXP 开头那次写入读的是别的语义（🟡 或为先清零再重算的模式）。**诚实标注：+0x258 的归属未钉死。**

### 20.2 XP 表的行查找与"难度列"（✅ 全确定）

`GetLevelRow(level)` impl `0x4e07fb0`：从 `this[+0x2d8]`（DT_PlayerLevelStatus DataTable）按行名查找行结构体。
**每行 XP 需求有两个字段**：`row[+8]`（低难度用）与 `row[+0xc]`（高难度用）。选择逻辑（✅ 直读，`raw_XPtoNext_full.txt`）：
```
if 挑战模式(obj[+0x2d0]非空 且 obj[+0x100]>1 且 this[+0x19c]==obj[+0x100]): useHard = 1
else: useHard = this[+0x254]   // 难度byte
xpCost(row) = useHard==1 ? (row[+0xc] >= 0 ? row[+0xc] : row[+8]) : row[+8]
```
- ✅ **高难度/挑战模式下读取 `+0xc` 列；该列为负数时回退 `+8` 列**。DT_PlayerLevelStatus 的双列结构与"难度越高升级越慢"的设计吻合。

### 20.3 升级判定与 XPToNextLevel（✅）

`GetXPToNextLevel` impl `0x4e08a10`：
```
if playerLevel >= maxLevel: return 0
sum = 0
for lv in 1..playerLevel:  sum += xpCost(GetLevelRow(lv))     // 累计到当前等级所需
nextCost = xpCost(GetLevelRow(playerLevel + 1))
return max(0, sum + nextCost - GetTotalXP())
```
`GetTotalXP` impl `0x4e07bf0`：普通模式返回 `GetRawTotalXP`（=`[+0x250]` ✅ 直读）。挑战模式有修正（`0x4e07c50` 起）：`[+0x274]+1` 计数与 `[+0x1dc]` 相等且 `[+0x1e0]!=0` 时返回 **4**（🟡 疑为"最终回合锁定显示满级"）；否则经 `0x4de3c30` 查表取值 `eax=[+4]`，非正时回退 RawTotalXP 🟡。
`AddPlayerLevel(n)`（thunk 内联 ✅）：`[+0x24c] = clamp([+0x24c]+n, 1, GetMaxPlayerLevel())`。
`GetMaxPlayerLevel` impl `0x4e084f0`：行数取自 DataTable（`[+0x2d8]` 表行数，**默认 0x14=20** ✅ 表缺失时），再被难度对象 `obj[+0x160]` clamp（`min(20, objMax)`）——✅ **20 级上限表驱动证实**。

### 20.4 升级时参数落表（LevelUpParamDiff）

`GetLevelUpParamDiff(fromLv, toLv, &out)` impl `0x4e08040`：取两行 `GetLevelRow` 然后调用 `0x4e00a70` 做**逐字段差分**（🟡 逐字段拷贝/相减，喂给成长画面"手牌+1 醉意上限+1"的 UI）。`GetLevelParams` impl `0x4e07ee0`：单行拷贝出 6 项参数。级别应用本体（把表值写进 +0x23c/+0x234/+0x248 等字段的函数）在 `ApplyGameOverGrowth`（impl `0x4e02b60` 链）🟡——本轮未完全展开，**升级写值路径的确切调用点开放**。

## 21. LP（残机）系统 ✅🟡

```
GetLP     = [+0x244] 直读 ✅          GetMaxLP = [+0x248] 直读 ✅
SetLP(v)  impl 0x4e0f960:  [+0x244] = clamp(v, 0, [+0x248])，变化则广播 +0xc0 ✅
AddLP(n)  impl 0x4e02950:  SetLP([+0x244] + n)（内部直接加再 jmp SetLP）✅
DecreaseLP impl 0x4e06390: SetLP([+0x244] - 1)；[+0x199]=0 ✅  ← 注意：无下限检查之外的任何条件！
ResetLP   impl 0x4e0d560:  SetLP([+0x248])（回满）✅
```
- ✅ **LP 是纯整数计数器：消费=减1，重置=回满到上限，上限[+0x248]由等级表(LP 0→3)写入**。
- 🟡 `DecreaseLP` 同时清零 `[+0x199]`（疑为"继续/复活已用"边沿标志）。**消费场景不在这些函数内**——DecreaseLP 的调用方在蓝图/别的 native（摔死免死/爆杯免败属 UI 流程层）。native 层只能确认：**LP>0 与否的判定不在 DecreaseLP 里做**（它无脑减1），所以"LP=0 时不可继续"的判断在调用方。`IsTrickOveruseSelfDestructPending` 与 LP 无关（见 §23）。
- 🟡 ResetLP 前半段（`0x4e0d570`）带条件：`[+0x3f0]==1` 且非挑战模式时走 `jmp -0x1d70` 的另一条路（🟡 疑为"酒神模式下 LP 不重置"或回标题特殊处理），否则清 `[+0x418]/[+0x419]` 标志、`[+0x1b0]` 归零、广播 `0x4e0af10`。细节未展开。

## 22. 醉意上限裁决：14 vs 15 ✅（矛盾解决）

```
GetBaseAlcoholMax impl 0x4e072b0:  return clamp32([+0x23c] + [+0x240])   ✅
  // +0x23c = 等级表写入的"基础上限"（SetAlcoholMax 写入处）
  // +0x240 = 加算修正（AddAlcoholMax 累加：灵魂/效果/道具）
GetAlcoholMax impl 0x4e07000: 遍历 [+0x470] TSet 收集所有"上限修正对象"（稀疏集迭代）🟡
  → 实际生效值由内部函数 0x4e04d00 计算：
EffectiveAlcoholMax impl 0x4e04d00 (✅ 完整直读):
  v = [+0x240] + [+0x23c]                        // 基础+修正
  soulObj = helper(0x4e086f0)()                  // 灵魂/修正持有者
  if soulObj: v += soulObj[+0x248] + soulObj[+0x2b0]   // 灵魂侧两项加成
  cap = obj[+0x2d0] ? obj[+0x2d0][+0xd8] : int32max    // ✅ 难度/关卡数据的上限硬帽
  return clamp(v, 0, max(0, cap))
SetAlcoholMax(v) impl 0x4e0f4d0: [+0x240] = min(v, cap) - [+0x23c]   ✅ 注意！写的是 +0x240（修正项），反算出修正=目标-基础
```
**裁决**：
- ✅ **生效路径是表驱动 + 修正叠加 + 硬帽**：`InitialAlcoholMax=14`（规则资产）与等级表 L1=15 **不冲突**——它们写入的是**不同字段**。等级表 L1 的 15 进 `[+0x23c]`（基础）；规则资产/初始化的 14 若生效只能走 `SetAlcoholMax`→`[+0x240]`（修正=14−15=**−1**）。🟡 推测：**14 是"新手保护"或某模式覆盖值，把 L1 的 15 压到 14**；或者 14 是另一难度表的值。两者经加算合成，无需二选一。
- ✅ 上限还有第三层：**难度/关卡数据的硬帽 `obj[+0xd8]`**（ceil），任何叠加都不能超过它。
- ✅ RefreshEffectiveAlcoholMax：`[+0x1e8]` 缓存有效值，变化时广播 `+0xa0`；`[+0x1ec]` 为暂停刷新标志。

## 23. 自毁计数归属（钉死）✅🟡

`IsTrickOveruseSelfDestructPending` impl `0x4def890`（✅ 主体直读）：
```
edi = playerStatus[+0x12c]             // ← 玩家侧 AlcoholMax（DrinkerStatus 偏移，§1 同源）
要求：非挑战模式、[rbx+0x240]!=0（🟡 NegaPulse/模式对象存在）
return edi <= 0                         // ✅ 醉意上限被压到 0 即"自毁待发"
```
- ✅ **推翻上轮猜测的一半**：`IsTrickOveruseSelfDestructPending` 本身**不是"用卡 3 次计数"**——它是「**醉意上限 ≤ 0**」判定！自毁的机制是：诡卡滥用把玩家的**醉意上限**压到 0（归零即死）。
- 真正的计数在 `NotifyTrickUsed` impl `0x4defc10`（✅ 主体）：
  - 调用前必过 `CanUseTrick`（`0x4dea6f0`，§11）；rdi = trick 对象，`rdi[+0x34]` = **trick 自身 ID/索引**，`this[+0x48c]` = 上次用的 trick（-1 初始化）
  - 每张卡的**使用次数**存在 `this[+0x328]` TMap（key=`trick+0x34`，`0x199430` AddOrEmplace）✅
  - 扫描 `rdi[+0xb0]/[+0xdc]` 的 TSet（元素 0xa8 字节，`byte[0]==1` 为激活）🟡——该 TSet 是 trick 对象内部的效果/计数表；`cmp edx,-1` 链是稀疏集遍历
  - `this[+0x568]/+0x56c` = 本次使用记录（trick 索引+ID），`+0x578/+0x580/+0x584` = 第二槽（🟡 疑为"本回合已用/自毁进度"双槽）
- 第三块（impl `0x4defac0`，紧随 Pending 之后）：`this[+0x1d8]` 全局序号递增，写入 record `+0xa8`；`trick[+0xac]` 拷入 record `+0xac`；`helper 0x4dee0d0(trick)` 返回该 trick 的**允许次数**（TSet 查找：`[+0x178]` 表按 key 取 `[+8]` 值），`min(16, 允许次数)` 与 `trick[+0xac]`（已用次数）比较 ✅ ——**`SelfDestructUseCount=3` 就是 helper 0x4dee0d0 从 trick 资产 TSet 里读到的 per-trick 阈值；超用判定=`trick[+0xac] >= min(16, threshold)`**。
- ✅ **最终模型**：每张诡卡有自己的已用计数 `trick[+0xac]` 与资产阈值（DA 里 SelfDestructUseCount=3）；超用 → 醉意上限被压（惩罚效果）→ `IsTrickOveruseSelfDestructPending` 通过 `[+0x12c]<=0` 检出 → 自毁演出。计数器字段在 **trick 对象 +0xac**，不在 subsystem。置信度：字段归属 ✅，阈值=3 的消费点 ✅，"压上限"的中间链路 🟡（NotifyTrickUsed 尾部 `0x4de9290`/`0x4df7b20` 未展开）。

## 24. NegaScale / NegaPulse 🟡（部分）

`GetNegaScale(idx)` impl `0x4df8c50`（✅ 直读）：`return clamp01(this[+0xa8 + idx*4])`——**每难度一档的 scale 数组**，0..1。
紧随其后的共享 helper（`0x4df8c70`，✅）揭示"档位加成"通用公式：
```
总加成 = max(组1和, 组2和, 组3和) 其中每组 = 4个float字段相加（仅当组启用byte!=0）
       + max(1, [+0x120]) - 1) * [+0x124]      // 层数 × 每层系数
```
🟡 应用于 NegaPulse 时：`+0x120` 疑为"NegaPulse 叠加层数"、`+0x124` 每层增量。**TP 加倍本体未逆出**（BCS_NegaPulseSubsystem 的触发器函数本轮未展开，仍是 ❌）。DA_NegaPulse 参数在 parsed_assets，触发条件建议实机或下一轮专攻 `0x4df8d80` 起的对象遍历区。

## 25. 其他成长参数（全部直读 ✅）

| 函数 | 实现 | 结论 |
|---|---|---|
| GetHandLimit | impl `0x4e07e00` | `[+0x234]` + soulObj`[+0x250]`，floor 0 ✅（与 §10 的 `+0x234` 完全互证）|
| GetInitialActiveTrickCount | thunk 内联 | `clamp([+0x278]+[+0x27c], 0, 5)` ✅ **初始诡卡数上限 5** |
| GetSoulCapacity / Variety | thunk 内联 | `[+0x264]` / `[+0x268]` 直读 ✅ |
| GetCumulativeXPTable | impl `0x4e07630` | 按 20.2 的 xpCost 规则**逐行累加**生成累计表（out TArray）✅ 成长画面"经验条"数据源 |
| GetXPProgressInCurrentLevel | impl `0x4e08830` | out 两个值都 = `max(1, xpCost(currentLevel行))` 🟡（形状怪：两个输出相同，疑为 progress/needed 的简化实现或本轮解读有漏——诚实标注）|
| ApplyGameOverGrowth | thunk→`0x4e02b60` | 入口确认，内部未展开 ❌（败北成长：即使 game over 也结算 XP 的函数，值得下轮专攻）|

## 26. 第三轮卡点与未解

| 项 | 状态 | 说明 |
|---|---|---|
| +0x258 字段归属 | 🟡 | AddBattleXP 清零 vs AddRunAlcoholConsumed 累加，两解读冲突 |
| 升级写值路径（表→+0x23c/+0x248 的调用点） | ❌ | 在 ApplyGameOverGrowth/SetPlayerLevel 链内，未展开 |
| 挑战模式 TotalXP=4 特判 | 🟡 | 形状确定语义猜测 |
| LP 消费场景 | 🟡 | native 只提供计数器；扣 LP 的触发在调用方（蓝图层）
| NegaPulse TP 加倍 | ❌ | 仅解出 NegaScale/档位公式，触发器未逆 |
| GetXPProgressInCurrentLevel 双输出相同 | 🟡 | 待实机对照 |
| +0x19c 杯数/醉意矛盾（上轮遗留） | 🟡 | 本轮无新证据，维持标注 |

## 27. 复现指南（第三轮增补）

```
cd E:\游戏移植\酒鬼\reverse
node disasm_raw.js <名字> <rva十六进制> [长度]   # 任意实现本体直反
NORET=1 node disasm_raw.js ...                   # 跨过 early-ret 看全函数
# exec thunk 在 groups.txt 的【第二份】同名数组（一般 rva 0x4d1xxxx-0x4d2xxxx 区）
# 实现本体在 0x4e0xxxx-0x4e1xxxx 区；getter 多内联在 thunk 内
# 产出证据文件：impl_X2_*.txt（thunk 全量）/ raw_*_impl.txt（本体）/ first_*.txt（thunk 首函数）
```

## 28. NegaPulse 演出/触发全破解 ✅🟡（第四轮）

> 证据文件：`reverse/raw_NegaPulse_full.txt`（0x4df8d80 起 773 行）、`raw_NegaHelper.txt`（包络）、`raw_NegaGate.txt`（触发门）、`raw_ArmImpl.txt`、`raw_PlayImpl.txt`、`raw_TickScan.txt`（tick/叠层）、`raw_Negad70.txt`（§24 档位公式复核）

### 触发链（全部 ✅ 直读）

```
GA_MainGameState_Cheer 蓝图：
  ArmForDrinkAnimation(alcoholSum, wouldBust)   // alcoholSum：双倍规则 tag 命中时传 0（隐藏演出），否则本轮饮酒量
    → impl 0x4d1b175 → 0x4df8ee0 PreparePulse(pulseObj, alcoholSum, ...)
       门函数 0x4df8d60（✅ 完整）：return pulseObj[+0x28]!=0 && alcoholSum >= pulseObj[+0x2c]
       —— [+0x28]=启用标志，[+0x2c]=最小醉意阈值（=DA_NegaPulse.MinAlcohol=5，与 Drink() 烈酒标志 [+0x1a1] 的 5 互证）
       过门后：复制 trick 配置（[+0x34]→[+0xa4] 强度，[+0x30]→[+0xac] 标志，[+0x38]→[+0xa8] 默认 0.35）
       [+0x80] = GetNegaScale(难度)               // clamp01(per难度数组)
       [+0x98] = 玩家 drinkerStatus 的挂点对象（[+0x4e0]）
  喝酒动画结束后 NotifyDrinkAnimationFinished → Play(magnitude=xmm1, rate=xmm2)
    → 0x4df95f0 StartPulse：如果 pulseObj[+0x40] 存在 → Reset 全部状态 →
       [+0x78]=magnitude（max 0），[+0x7c]=rate（max 0），[+0x74]=层数=0，[+0x84]=rate初值
       [+0x70]=1(激活)，scenecomp[+0xa1c]|=1 → 0x4df8d80 首次应用材质参数
```

### 演出本体（✅ 数学完整）

- **包络求值 `0x4df8a50(phase, track)`**（raw_NegaHelper.txt 全解）：
  ```
  result = 0; weight = 1.0
  for layer in 0..DA[+0x120]:           // DA[+0x120]=层数上限
    if track[+0]:                        // 曲线启用 byte
      x = phase - layer * DA[+0x124]    // 每层相位递减 ×每层系数
      x 经 attack[+8]/hold[+10]/release[+14] 三段分段：
        attack 段: t=x/attack → 曲线对象[+28]采样 或 pow 缓动（[+18]=ease类型,[+1c]=指数）
        hold 段: 1.0
        release 段: 1-缓动值
      clamp01
      result = max(result, weight * env)
    weight *= DA[+0x128]                 // 几何衰减权重
  return result * track[+4]              // track 总幅度
  ```
- **三条材质轨道**（0x4df8d80）：`track@+0x70/+0xb0/+0xe8` 三条 NegaPulseTrack，`结果 × obj[+0x78](magnitude) × obj[+0x7c](rate)` 写入后处理材质 M_PP_NegaPulse 的标量参数（FName 参数，非字符串常量）+ `rsi+0x48/0x58` 两个 vector 参数。✅ 纯视觉。
- **tick 叠层/衰减（0x4df9880 起，raw_TickScan.txt）**：
  ```
  obj[+0x3c] += max(0, dt缩放)           // 累计强度（dt 来自 [+0x87c]）
  while obj[+0x50] < DA[+0x120] 且 layer*DA[+0x124] <= obj[+0x3c]:
    spawn 一层视觉涟漪（0x428923d0，带 [+0x4c] 参数）；obj[+0x50]++
  // 结算线：调用 §24 档位公式 0x4df8c70(DA) —— max(三组4-float和) + (max(1,[+0x120])-1)*[+0x124]
  if 公式值 > obj[+0x3c]: → 收尾 Reset（0x4df9750）
  还有 rate 衰减路径：[+0x7c] 用 ([+0x28]时间的 qword 计数 × xmm8) 从初值递减
  ```
- **结束方式**：`EndFallback`/`AfterEnd` 两个 tag（宽字符串直读 0x147937208/0x147937220）：`[+0xac]==1` 用 AfterEnd，否则按 `[+0xa4]`(强度)>0 选 tag——🟡 推测对应"正常结束/强制收尾"两版收场动画。

### DA_NegaPulse 参数（uexp 91 字节直读，✅ 浮点确凿/字段名🟡）

```
NegaScale 数组(难度4档) = [0.711, 0.676, 0.621, 0.641]   // @0x11..0x24，与 GetNegaScale clamp01 直读互证
幅度基数 = 1.0 (@0x25)；每层系数 DA[+0x124] = 0.677 (@0x29)   // 层相位递减
attack=0.435  hold=0.07  release=0.835 (@0x2f/0x33/0x37)    // 三段包络时间
release 后值 = 1.552 (@0x3c)🟡；层权重衰减 DA[+0x128] = 0.3 (@0x41)🟡
0.26 (@0x47)🟡、0.6 (@0x4f)🟡；结尾 4 字节 0x9e2a83c1 = float -0.0653🟡
MinAlcohol=5（不在 uexp float 区，疑在前缀 int 区 0x00-0x10：字节块 01 04 01 02 01 02 01 08 02 02 03 05 05——🟡 尾部 "05 05" 疑为 MinAlcohol/难度槽，未完全解析）
```

### TP 加倍逻辑——❌ 不存在，推翻前提（诚实裁决）

**关键结论："TP 加倍"这个机制在 native 里不存在，是逆向任务书的误读。** 证据：
1. TP 累加链已全解（见 §29）：`Drink() r13d>0 → 0x4da7270(按 drinker 是 PLAYER_ALCOHOL_TOTAL/FAM_ALCOHOL_TOTAL 宽字符串直读分发) → 0x4e02960：[+0x258] = clamp(旧+delta, ≤0x7fffffff)，+0x41a 脏标志广播。全程**纯整数加法，无任何倍率、无任何乘法**。
2. NegaPulse 子系统全部函数（0x4df8c50-0x4df9e00 区 773 行）**只读写视觉材质参数与层计数**，唯一读到的"玩法数值"是 alcoholSum（仅用于触发门槛和幅度）——它消费醉意，不生产 TP。
3. TP 唯一的特殊消费是 `ChoiseSkillItem` 蓝图：`TotalTP==3 → SetTotalTP(0) + 免费3选1`（§2.8 已裁决，字节码直读）。
4. "双倍规则 tag"（Cheer 字节码 `SelectInt(0, alcoholSum, hasTag)`）是**隐藏演出**开关：tag 命中时 NegaPulse 静默，传 0 给 Arm——不是加倍 TP，是"该规则下演出不播"。🟡 该 tag 的具体规则归属仍在蓝图层。
5. `CoinGainedMultiplier`/`CoinUsedMultiplier` 的乘除对称模式（GA_SkillEffect_MultiplyCoin）只作用于金币，与 TP 无关。

🟡 残留疑点：ticks 结算线 `0x4df8c70(档位公式) > obj[+0x3c]` 触发 Reset——档位公式**复用**在 NegaPulse 衰减判定里（max(组1,组2,组3)+(层数-1)×系数 的形状不变，但三组 float 来自 DA[+0xf0-0xfc]/[+0xb8-0xc4] 等轨道字段，不是玩法加成）。§24 的"档位加成公式"语境应重新理解为**视觉包络的层叠结算**，不是玩法数值。

## 29. Drink() effects 多态区段——✅ 破解（统一结构，不是各自为政）

> 证据：`raw_PerDrinkAlcohol.txt`（0x4da7430）、`raw_EffectXform.txt`（0x4cf45c0）、`raw_TPhelper1/2.txt`、`raw_AddTPsink.txt`（0x4e02960）、`raw_TPAccum.txt`（0x4dd70f0）、`raw_EffectApply.txt`（0x4dd9230）

### 统一模式裁决：✅ 单一接口，覆盖全部效果类

**核心发现：`effects` 数组元素的统一约定是「int → int 变换器」，分发点唯一**：

```
0x4cf45c0 TransformDispatcher(effectObj, value):          // ✅ 全解
  FindFunction(effectObj->class, FName) 或 vtable[+0x250] 调用
  (UE 标准 ProcessEvent 模式：in/out 结构体 8 字节 {in:int32, out:int32})
  default native（0x4cf4650）= return value（恒等直通）
```

**每杯酒的处理管线（0x4da7430 PerDrinkAlcohol，✅ 全解）**：
```
alcohol = clamp(drink 原醉意, -99, +99)          // ebp=0x63, -0x63 双 clamp 直读
if drink[+0x54]==0 (未消耗标志):                  // je 分支
  foreach effect in effects:
    newV = TransformDispatcher(effect, alcohol)
    if newV > alcohol: alcohol = newV            // ✅ 只增不减（取最大值链！）
else:                                            // 已消耗
  foreach effect: alcohol = TransformDispatcher(effect, alcohol)  // 直取最后值
final = clamp(alcohol, -99, +99)；写回 drink[+0x58]；Σ 累加进 r13d（回合醉意增量）
```

**客观语义**：效果链是**最大值聚合**（未消耗杯）——多个增益效果取最强者而非叠加！🟡（`cmp eax,edi; jle skip` 序列直读，语义反直觉但汇编确凿。消耗杯路径则直接串联覆盖。）

### 效果类语义（蓝图源直读 + DA 参数交叉验证 ✅）

| 类 | 频次 | 精确语义 | 参数 |
|---|---|---|---|
| OffsetAlcoholResult | 8 | 变换结果 ±value（恶魔之肝 -1..-4 减醉意；烂醉 +1..+4 增醉意） | `Value` int ✅ |
| ReduceAlcoholResultRandom | 3 | randomPercent% 概率减免（双杯双饮 10/25%） | `RandomPercent` ✅🟡 |
| MultiplyGlassAlcohol (GA) | 4 | 玻璃上 `DrinkData.Alcohol ×= MultiplyValue`（MultiplyValue=AbilityLevel=技能 rank），**改的是杯底数不是变换器** | ✅ 蓝图源直读 |
| SelectGlass_MultiplyAlcohol (GA) | 4 | 选中杯 `EffectToDrink.Multiplier = 杯原Multiplier × AbilityLevel`+翻开演出 | ✅ 蓝图源直读 |
| MultiplyCoin (GA) | — | 激活时 `CoinGainedMultiplier ×= level`、`CoinUsedMultiplier = level`；结束时**除回去**复原 ✅ 对称乘除模式 | ✅ |
| SelectGlass_CheckGlassAlcohol | 4 | 辨认杯种类（纯信息，不变换） | 无参数 ✅ |
| SelectGlassTwice/Fam | 4+4 | 选两杯（流程类，不变换） | ✅ |
| RemoveGlass | 4 | GlassPlacementHandler.RemoveGlassFromBoard 直移杯 | ✅ |
| ChangeDrink_CoinFlip | 4 | 硬币翻转换酒（DrinkTransform 规则） | ✅🟡 |
| FixGlassAlchool | — | `Alcohol = FixAlchoolValue` 定值覆盖（存档原值数组） | ✅ |
| AddDrawCard | 6 | randomPercent% 概率把 additionalSkillItemDataAssets 加进抽卡池 | ✅ |
| AddAlcoholToPlayer/AddAlcoholMax | 4+4 | 直接改 drinkerStatus 醉意/上限（冷静 -8/-10、-3..-1）——**不走 Transform 链，直接写字段** | `Value` ✅ |
| GiveDeltaAlcohol | 4 | 把醉意差值转移给对方（呕吐之吻）🟡 | — |
| ClearCards/ChangeOtherCardRandom | 4+4 | 手牌操作（replacementSkillItems 替换池） | ✅ |

### "Multiplier 消费"真相 ✅

`EffectToDrink.Multiplier`（glass 结构体字段，BCS_GlassEffectToDrink native struct）**不由 Drink() 的 Transform 链消费**——它在 GA 蓝图层直接乘进 `DrinkData.Alcohol`（MultiplyGlassAlcohol 蓝图源：`Multiply_IntInt(DrinkData.Alcohol, MultiplyValue)` 然后写回 `DrinkData.Alcohol`）。即：**倍率在杯数据落桌时 already baked 进 alcohol int，Drink() 读到的就是乘后值**。native 侧不存在"乘倍率"的浮点逻辑——全部是 int 变换。✅（这也解释了为什么 Drink() 1130 行汇编里完全没有 mulss 作用于醉意。）

### TP 累加补充（✅ 完整闭环）

```
0x4da7270：取 drinker 的 class 判定（0x4ce99e0 IsA），按 PLAYER_ALCOHOL_TOTAL/FAM_ALCOHOL_TOTAL
  （宽字符串 0x1479355d8/0x147935608 直读）分发 → 0x4e02960 加进对应统计器 [+0x258]（int 溢出 clamp INT_MAX，脏标志 +0x41a 广播）
0x4da70a0：成就/统计并行路径（0x4dd70f0 遍历账本记录 +0x18 状态字节，0/2 两态；byte=2 且计数>0 时清零记账）
——🟡 账本语义疑为"按酒统计成就进度"（GetDrunkTotalXP 类），不影响主流程
```

## 30. 第四轮卡点与未解（最终）

| 项 | 状态 | 说明 |
|---|---|---|
| TP 加倍 | ❌→✅裁决 | **机制不存在**——任务前提推翻；TP 全链纯整数加法，满 3 清零换卡 |
| NegaPulse MinAlcohol 字段解析 | 🟡 | uexp 前缀 int 区 12 字节未完全 parse；触发门"启用+alcoholSum≥阈值"形状 ✅ |
| 效果 Transform 的 FName | 🟡 | 统一入口 ✅，但具体函数名未能从 FName 池解码（不影响移植——蓝图效果类按语义表实现即可） |
| 最大值聚合 vs 直觉叠加 | 🟡 | 汇编确凿但建议实机验证一次（双增益场景） |
| 双倍规则 tag 归属 | 🟡 | 蓝图层 HasMatchingGameplayTag，tag 内容被 disasm 抹成空 struct（BytecodeDumper 局限） |
| NegaPulse track 三个材质参数名 | 🟡 | FName 常量非字符串，美术层移植时按 M_PP_NegaPulse 材质球直读更快 |

## 31. 复现指南（第四轮增补）

```
cd E:\游戏移植\酒鬼\reverse
NORET=1 node disasm_raw.js <名> <rva> <len>   # 本轮新增证据：raw_NegaPulse_full/NegaHelper/NegaGate/
                                             # raw_ArmImpl/PlayImpl/TickScan/PerDrinkAlcohol/EffectXform/
                  
