# Marmot EVM 合约迁移设计文档

| 字段 | 值 |
| --- | --- |
| Title | Marmot: Solana → EVM Bonding-Curve Launchpad Migration |
| Author | TBD |
| Date | 2026-09-05 |
| Status | **Draft rev. 5 (2026-09-05): quote tokens bound (BSC USDT / Robinhood USDG)** |
| Source program | `D:\anchor\marmot` (`programs/marmot/src/lib.rs`, 766 lines) |
| Source program id | `89aUz6ErJRrPqP9znC8St6hHZp1RmMmio7LrxttL4EPk` |
| Target repo | `D:\marmot_evm` |
| Chains | **BSC (56)** 与 **Robinhood Chain (4663)**；非 ETH/Base |
| Quote | **BSC USDT / Robinhood USDG**（ERC-20）；毕业 **8888** 报价单位 |
| DEX | **Uniswap V4**（非 Pancake V2 / Uniswap V2） |
| Audience | 实现代理 / 资深合约工程师 |

本文以源码 + **2026-09-04 产品决议**为准，**2026-09-05** 将报价资产定为 BSC **USDT** / Robinhood **USDG**。Solana 行为差异必须显式写出，禁止 silent copy。

---

## Product decisions (2026-09-04)

九条产品答案已绑定，不再作为 Open Questions 讨论：

1. **目标链：BSC 与 Robinhood Chain。** 均为 EVM。不上 Ethereum / Base。BSC `chainId=56`，gas=BNB。Robinhood Chain 为 Arbitrum Orbit L2，`chainId=4663`（`0x1237`），gas=**ETH**，RPC `https://rpc.mainnet.chain.robinhood.com`，explorer `https://robinhoodchain.blockscout.com`，testnet `chainId=46630`。文档：`https://docs.robinhood.com/chain/connecting`。
2. **毕业按 8888 报价稳定币重标定。交易资产是链上 USD 稳定币，不是 native BNB/ETH。** BSC 用 Binance-Peg **USDT**，Robinhood 用 **USDG**。内盘买卖为 ERC-20 `transferFrom`。gas 仍为各链 native。
3. **流动性策略 AllReserves。** v1 ABI **删除** `liquidityPolicy` / PriceMatch。剩余报价资产 + 剩余 token 全部进官方 V4 池。
4. **手续费 2% = 200 bps**（Solana 0.02% 的 100× 有意变更）。`MAX_FEE_BPS = 1000`。默认 `feeBps = 200`。
5. **首购与普通买同一套手续费。**（KD 7）
6. **`creationFee` 测试为 0，主网稍后定。** 参数化。以报价稳定币收取，不是 native。
7. **Admin 为 EOA。** 不要 timelock / Safe。保留 `AccessControlDefaultAdminRules` 做 EOA 之间双步移交。记录密钥丢失风险。`rescueGraduation` 由该 EOA 操作。
8. **主网不启用 ManualPull。** ABI 保留 `collectForMigration` 供测试/急救；`Deploy.s.sol` **不得**授予 `MIGRATOR_ROLE`。默认只走链上毕业。
9. **禁止链下抽资产再加池。毕业 = 链上 Uniswap V4 加流动性。** 删除 V2 `pair.mint` / `addLiquidityETH` / `getPair` / `MINIMUM_LIQUIDITY` 作为默认路径。

---

## Overview

Solana Marmot 是 pump.fun 风格发射台：预创建 decimals=9 的 SPL mint，曲线用 SOL `f64` 做到 59 SOL 毕业，运维账户链下加池。EVM 版本在 `D:\marmot_evm` 用 Foundry 重写为 Factory + ERC-20 clone + 每币 BondingCurve clone + 数学库 + **Uniswap V4 Hook**。

内盘以链上 **USD 稳定币**为报价资产（BSC **USDT**，Robinhood **USDG**），毕业阈值 **8888** 报价单位（x 轴按 `8888/59` 缩放，使 T(0,G) 仍约为 7.995e8 枚）。手续费 **200 bps**。毕业时曲线经 `PoolManager.unlock` 初始化官方 hooked pool，并 mint **full-range** 仓位（owner=曲线，不发 PositionManager NFT，不可减仓）。目标链 **BSC + Robinhood Chain** 各部署一套不可升级 Factory。

---

## Background & Motivation

Solana 实现见 `lib.rs`（已通读）。指令：`init_program`、`create_token`（首购**不**收费）、`buy`/`sell`（`f64`）、`start_migration`（硬编码运维）、`withdraw_protocol_fee`。曲线 `K=29200000000`、`B=25.5`、`G=59` SOL，`TRADE_FEE_LEVEL=5000`（0.02%），供给 10 亿枚 × 9 decimals。

EVM 必须修：`f64`、弱账户校验、无滑点、无重入防护、硬编码公钥、毕业阈值分叉、Launch 无 event。产品决议进一步把报价资产、毕业市值、费率、DEX 从「对齐 Solana 数值」改为 USD 稳定币 / 8888 / 2% / Uniswap V4。

---

## Goals & Non-Goals

### Goals

- Foundry 仓库可编译测试；BSC 与 Robinhood 各一份部署参数。
- 创建代币、USDC 内盘买卖、200 bps 费、8888 USDC 毕业、V4 加池、费用 USDC 提取。
- 曲线形状对齐 Solana：T(0, 8888 USDC)=T(0, 59 SOL)（整数 floor）；买卖 roundtrip ≤ 2 quote-wei。
- 安全：重入、滑点 `minOut`、SafeERC20、V4 hook 门控、转账限制直到 `Migrated`、整数溢出。
- 事件字段为整数（quote-wei / token-wei）。
- 合约实现不可升级；`feeRecipient` 现读；DEX/曲线参数只影响新币。

### Non-Goals

- 前端、完整索引器、跨链映射已有 SPL。
- Ethereum / Base 部署。
- Pancake V2 / Uniswap V2 / V3 毕业。
- PriceMatch 削报价、改 10 亿供给。
- ERC-404、Votes、timelock/Safe 强制。
- 链上 per-address create 速率限制（`creationFee` 默认可为 0）。
- 把 Solana `tests/marmot.ts` 密钥拷进本仓。

---

## Source-of-Truth Audit（Solana，仍有效）

| 常数 | `lib.rs` | EVM 对应 |
| --- | --- | --- |
| `MAX_POOL_SOL_TARGET=59.0` | 毕业 SOL | **改为 8888 USDC**（x 轴 × 8888/59） |
| `TRADE_FEE_LEVEL=5000`（0.02%） | `amount/5000` | **改为 200 bps** |
| `TOTAL_SUPPLY_LAMP=1e18` | 10 亿 × 9dp | 10 亿 × **18dp** = `1e27` |
| `MAX_SELL_LIMIT=5e16` raw | 5000 万枚 | `50_000_000e18` |
| `K=29200000000`, `B=25.5` | human SOL | `K'=K×8888/59`, `B'=B×8888/59` |
| 首购不收费 | `create_token` 无 fee | **收费**（与 buy 相同） |
| 毕业 59 vs 59e9-10 | 不一致 | 单一 `reserveQuote == graduationQuote` |

Solana 差分 oracle 仍用 `cal_buy_token_amount` 的 `end_sum-start_sum` op-order，对照的是**未缩放**的 59 SOL 曲线。EVM 整数锁的是**缩放后** 8888 USDC 向量。FFI 不得把 8888 向量「修正」到 59 SOL 的 f64。

---

## Proposed Design

### 仓库与工具链

| 项 | 选择 |
| --- | --- |
| Foundry + solc `0.8.28` + evm `cancun` | 双链均按 cancun 编译 |
| OZ 5.2 非 upgradeable | Factory：`Math`、`Clones`、`AccessControlDefaultAdminRules`、`ReentrancyGuard`、`SafeERC20` |
| OZ 5.2 upgradeable | Token/Curve clone：`ERC20Upgradeable`、`ERC20PermitUpgradeable`、`ReentrancyGuardUpgradeable`、`Initializable`；`__ERC20_init` / `__EIP712_init`；ERC-7201 vs 业务 slot 0 |
| Uniswap v4-core + v4-periphery | `forge install uniswap/v4-core` 与 `uniswap/v4-periphery`，**钉到与下列主网地址同一字节码的 tag/commit**（部署清单写入 hash）。测试用 `TickMath`、`LiquidityAmounts`、`Hooks`、`HookMiner` |
| 依赖 | `forge install OpenZeppelin/openzeppelin-contracts@v5.2.0`；`...-upgradeable@v5.2.0` |

`foundry.toml` rpc：

```toml
[rpc_endpoints]
bsc = "${BSC_RPC_URL}"
bsc_testnet = "${BSC_TESTNET_RPC_URL}"
robinhood = "${ROBINHOOD_RPC_URL}"
robinhood_testnet = "${ROBINHOOD_TESTNET_RPC_URL}"
```

默认 `https://rpc.mainnet.chain.robinhood.com` 可作为 robinhood fallback 注释，不写死私钥。

`remappings.txt`：

```
@openzeppelin/contracts/=lib/openzeppelin-contracts/contracts/
@openzeppelin/contracts-upgradeable/=lib/openzeppelin-contracts-upgradeable/contracts/
@uniswap/v4-core/=lib/v4-core/
@uniswap/v4-periphery/=lib/v4-periphery/
forge-std/=lib/forge-std/src/
```

### 目录树

```
D:\marmot_evm\
  foundry.toml
  remappings.txt
  docs/MARMOT_EVM_MIGRATION.md
  src/
    MarmotFactory.sol
    MarmotToken.sol
    MarmotBondingCurve.sol
    MarmotHook.sol
    libraries/BondingCurveMath.sol
    interfaces/IMarmotFactory.sol
    interfaces/IMarmotBondingCurve.sol
    interfaces/IMarmotToken.sol
    interfaces/IMarmotHook.sol
    errors/MarmotErrors.sol
  test/
    BondingCurveMath.t.sol
    harness/BondingCurveMathHarness.sol
    MarmotToken.t.sol
    MarmotFactory.t.sol
    MarmotBondingCurve.t.sol
    MarmotHook.t.sol
    MarmotMigration.t.sol
    Invariants.t.sol
    ForkBsc.t.sol
    ForkRobinhood.t.sol
    mocks/MockERC20.sol
    vectors/curve_vectors_q18.json
    vectors/curve_vectors_q6.json
  script/
    DeployBsc.s.sol
    DeployRobinhood.s.sol
    MineHookSalt.s.sol
```

### 架构

```mermaid
flowchart LR
  subgraph Users
    C[Creator]
    T[Trader]
  end
  subgraph Marmot
    F[MarmotFactory]
    Tok[MarmotToken clone]
    Crv[MarmotBondingCurve clone]
    H[MarmotHook]
    Math[BondingCurveMath]
  end
  subgraph Tokens
    U[USDC]
  end
  subgraph V4
    PM[PoolManager]
    Pool[Hooked Pool]
  end
  C -->|createToken USDC approve| F
  F --> Tok
  F --> Crv
  T -->|buy/sell USDC| Crv
  Crv --> U
  Crv --> Math
  Crv -->|migrate unlock| PM
  H --> PM
  PM --> Pool
```

每币一条曲线 clone（隔离储备）。Hook **每个 Factory 一个**（CREATE2 挖盐对齐 hook flags）。

### 账户映射

| Solana | EVM |
| --- | --- |
| Program | `MarmotFactory` + implementations + `MarmotHook` |
| SPL mint | `MarmotToken` clone，18 decimals |
| `sol_vault` | 曲线持有的 **USDC** `reserveQuote` |
| `token_vault` | `reserveToken` |
| 用户 ATA | ERC-20 余额；`Migrated` 前仅与曲线互转 |
| 运维迁移账户 | 链上 `migrate()` → V4；`collectForMigration` 保留但不授角色 |
| 手续费账户 | `factory.feeRecipient()` 现读，USDC |

不变式：

```
quote.balanceOf(curve) >= reserveQuote + feeAccrued
token.balanceOf(curve) >= reserveToken
Migrated 后官方池 liquidity > 0 且 position 在曲线、不可 decrease
```

### 指令映射

| Solana | EVM | 单位 |
| --- | --- | --- |
| `init_program` | Factory 构造 + hook CREATE2 | — |
| `create_token(..., sol f64)` | `createToken(CreateParams)` **非 payable**；可选 `firstBuyQuoteIn` USDC | quote-wei / token-wei |
| `buy(sol f64)` | `buy(recipient, quoteIn, minTokensOut)`；`transferFrom` USDC | quote-wei 含 fee |
| `sell(u64)` | `sell(tokenAmount, minQuoteOut, recipient)`；付出 USDC | token-wei / quote-wei |
| `start_migration` | `migrate()` → V4 unlock + full-range mint | — |
| `withdraw_protocol_fee` | `collectFees` / `collectCreationFees` 推 USDC | quote-wei |

无 `deadline`。无 native `receive` 交易路径。

---

### 报价资产 = 链上 USD 稳定币

**买卖不是 `payable`。** gas：BSC 用 BNB，Robinhood 用 ETH。

| 链 | 默认 quote | decimals | 备注 |
| --- | --- | --- | --- |
| BSC (56) | Binance-Peg USDT `0x55d398326f99059fF775485246999027B3197955` | **18** | BEP20USDT / BSC-USD。Circle 无 BSC native USDC；本项目 **不用** Binance-Peg USDC。**BSC 默认。** |
| Robinhood (4663) | USDG `0x5fc5360D0400a0Fd4f2af552ADD042D716F1d168` | **6** | 官方列表仅 WETH + USDG。Tether 未上 RH；explorer 上的 USDT 为假币。**Robinhood 默认。** 可用 `QUOTE_TOKEN` / `ROBINHOOD_USDG` 覆盖。 |

Factory 构造读取 `quoteToken.decimals()`，`require(d==6 || d==18)`，存 `quoteDecimals`。`graduationQuote = 8888 * 10**quoteDecimals`。

- 18dp：`graduationQuote = 8888 ether` = `8888000000000000000000`
- 6dp：`graduationQuote = 8_888_000_000`

存储命名：`reserveQuote`、`graduationQuote`、`feeAccrued`（均为 quote-wei）。禁止再出现 `reserveNative` 作为规范名。

### 曲线标定（保持 token 分布）

λ = 8888/59。`B' = 25.5λ = 226644/59`，`K' = 29200000000λ`。

于是 T(0, 8888 USDC) = T(0, 59 SOL)（有理数恒等）。

**禁止**把旧 `K=29200000000`、`B=25.5` 直接套在 G=8888 上（会在远小于 8888 处卖光）。

精确整数（`quoteDecimals = d`，`SCALE = 10**d`，token 18dp）：

```text
startNum = startQuote * 59 + 226644 * SCALE
endNum   = (startQuote + quoteIn) * 59 + 226644 * SCALE
K59      = 29_200_000_000 * 8888 * 59    # 15312246400000000

tokensOut = mulDiv(K59 * SCALE, quoteIn * 1e18, startNum * endNum)   # floor

quoteOut  = mulDiv(tokenIn * endNum, endNum, K59 * 1e18 * SCALE + tokenIn * 59 * endNum)  # floor
```

`K59 = 15312246400000000`。分母 `startNum*endNum` 在 G=8888e18 时 ~5.6e47，分子在 mulDiv 512-bit 内（见溢出节）。

6dp 与 18dp 在「整数个 USDC」边界上 **token-wei 逐 bit 相同**（已用上述公式验证 0→8888）。

#### 锁死向量（token-wei，两种 quote decimals 相同）

`test/vectors/curve_vectors_q18.json` / `_q6.json`（q6 的 quote 字段 ÷ 10^12）：

| startQuote | quoteIn | tokensOut |
| --- | --- | --- |
| 0 | 1 USDC | `298014513763494484837335` |
| 0 | 100 USDC | `29052903671445184651540539` |
| 100 USDC | 1 USDC | `283086043589765498732335` |
| 0 | 8888 USDC | `799535909038171481610395637` |

剩余供给：`1e27 - T(0,G) = 200464090961828518389604363`（与旧 59 SOL 整数剩余相同）。

roundtrip：`quoteOut(start+din, tokensOut(start,din)) ∈ [din-2, din]`。实测 1 wei。

毕业时 DEX AllReserves 现货仍比曲线收盘贵约 **20.36%**（形状相似，有意接受）。

#### 溢出

G=8888e18，`endNum = 8888e18*59 + 226644e18 = 751036e18`。`endNum^2 ≈ 5.64e47`。`tokenIn(1e27)*endNum^2 ≈ 5.64e74 < 2^256≈1.16e77`。仍强制 `Math.mulDiv`。

`T(∞)=K/B≈1.145e9 > 1e9`。`G_max ≈ 26475` USDC。`8888 < G_max`。`setCurveParams` 仍 `require(tokensOut(0,G) < totalSupply)`。

#### 伪代码

```solidity
library BondingCurveMath {
    using Math for uint256;
    uint256 internal constant K59 = 15_312_246_400_000_000; // 292e8 * 8888 * 59
    uint256 internal constant B_NUM = 226_644;              // 25.5 * 8888
    uint256 internal constant LAM_DEN = 59;
    uint256 internal constant WAD = 1e18;

    function tokensOut(uint256 start, uint256 quoteIn, uint8 qdec) internal pure returns (uint256) {
        if (quoteIn == 0) return 0;
        uint256 SCALE = 10 ** qdec;
        uint256 startNum = start * LAM_DEN + B_NUM * SCALE;
        uint256 endNum = (start + quoteIn) * LAM_DEN + B_NUM * SCALE;
        return Math.mulDiv(K59 * SCALE, quoteIn * WAD, startNum * endNum);
    }

    function quoteOut(uint256 end, uint256 tokenIn, uint8 qdec) internal pure returns (uint256) {
        if (tokenIn == 0) return 0;
        uint256 SCALE = 10 ** qdec;
        uint256 endNum = end * LAM_DEN + B_NUM * SCALE;
        uint256 den = K59 * WAD * SCALE + tokenIn * LAM_DEN * endNum;
        return Math.mulDiv(tokenIn, endNum * endNum, den);
    }
}
```

---

### 手续费（200 bps）

唯一规范（buy / quoteBuy / 首购）：

```text
curveIn = mulDiv(quoteIn, 10_000, 10_000 + feeBps)     # 10200 when 200
if curveIn + reserveQuote > graduationQuote:
    curveIn = graduationQuote - reserveQuote
fee    = mulDiv(curveIn, feeBps, 10_000)
refund = quoteIn - curveIn - fee                       # USDC transfer 回 payer
```

`quoteIn==0` 或 `curveIn==0` → `ZeroAmount`。fee **不**进 `reserveQuote`。

锁死（`feeBps=200`，从 0 开始）：

| quoteIn | curveIn | fee | refund | graduates |
| --- | --- | --- | --- | --- |
| 1 USDC (1e18) | `980392156862745098` | `19607843137254901` | `1` | false |
| **8888 USDC (18dp)** | `8713725490196078431372` | `174274509803921568627` | `1` | **false** |
| **`9065760000000000000000`** | `8888000000000000000000` | `177760000000000000000` | `0` | **true** |
| 8888 USDC (6dp) | `8713725490` | `174274509` | `1` | **false** |
| **`9065760000`** (6dp) | `8888000000` | `177760000` | `0` | **true** |

从空池打满：`quoteIn_grad = graduationQuote * 10200 / 10000`。

- 18dp：`9065.76e18` = `9065760000000000000000`
- 6dp：`9065760000`

**禁止**把「转账 8888 USDC」写成毕业条件。测试：从 0 `buy(8888 USDC)` 后 `status==Active`。

`MAX_FEE_BPS = 1000`。sell：`fee = mulDiv(gross, feeBps, 10000)`，用户得 `gross-fee`。

---

### 创建与买卖（USDC）

```mermaid
sequenceDiagram
  participant U as Creator/Trader
  participant F as Factory
  participant Q as USDC
  participant Tok as Token
  participant Crv as Curve

  U->>Q: approve(Factory or Curve)
  U->>F: createToken(params, firstBuyQuoteIn)
  F->>Q: transferFrom(U, F, creationFee)
  F->>F: creationFeeAccrued += creationFee
  F->>Tok: clone + initialize + mint to curve
  F->>Crv: initialize(CurveInit)
  alt firstBuyQuoteIn > 0
    F->>Crv: buyFor(U, U, firstBuyQuoteIn, minTokensOut)
    Crv->>Q: transferFrom(U, Crv, firstBuyQuoteIn)
    Crv->>Crv: splitBuyValue; reserveQuote += curveIn; feeAccrued += fee
    Crv->>Tok: transfer(U, tokensOut)
    Crv->>Q: transfer(U, refund)
  end
```

`CreateParams`：`name` 1..32 bytes、`symbol` 1..16、`uri` 0..256、`salt`、`minTokensOut`、`firstBuyQuoteIn`。

Factory **非 payable**。无 `_acceptingRefund` / 交易用 `receive`。`receive()` revert（若保留）。

`creationFee` 为 USDC。累计 `creationFeeAccrued`。`collectCreationFees` 推 USDC 到现读 `feeRecipient`。

必测：零首购；连续两笔 `creationFee>0`；`firstBuyQuoteIn = 9065760000000000000000` 毕业（18dp）；`8888 ether` 不毕业。

买卖：

- `buy`/`sell` 仅 `Active`。打满 `reserveQuote == graduationQuote` → `Graduated` + `graduatedAt`。
- 截断后仍检查 `minTokensOut`；前端必须 `quoteBuy`。
- `maxSellAmount` 默认 5000 万枚。
- Pause：阻断 create/buy/sell；不阻断 migrate/collect/rescue。无 `exit()`。
- 曲线 `receive` revert。

---

### 毕业：Uniswap V4

删除 V2 路径。官方池由 **PoolKey.hooks = MarmotHook** 唯一确定。

#### 部署地址（规范）

**BSC (56)**

| 合约 | 地址 |
| --- | --- |
| PoolManager | `0x28e2Ea090877bF75740558f6BFB36A5ffeE9e9dF` |
| PositionManager | `0x7A4a5c919aE2541AeD11041A1AEeE68f1287f95b`（**migrate 不用**） |
| StateView | `0xd13Dd3D6E93f276FAfc9db9E6Bb47C1180aeE0c4` |
| Permit2 | `0x000000000022D473030F116dDEE9F6B43aC78BA3`（migrate 不用） |

**Robinhood Chain (4663)** — `https://github.com/Uniswap/contracts/blob/main/deployments/4663.md`

| 合约 | 地址 |
| --- | --- |
| PoolManager | `0x8366a39cc670b4001a1121b8f6a443a643e40951` |
| PositionManager | `0x58daec3116aae6d93017baaea7749052e8a04fa7`（不用） |
| StateView | `0xf3334192d15450cdd385c8b70e03f9a6bd9e673b` |
| V4Quoter | `0x8dc178efb8111bb0973dd9d722ebeff267c98f94` |

#### MarmotHook

每个 Factory 一个。Constructor：`MarmotHook(address factory_)`，`factory` immutable。

Flags（v4-core `Hooks.sol`）：

```solidity
uint160 constant FLAGS = Hooks.BEFORE_INITIALIZE_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG;
// BEFORE_INITIALIZE = 1 << 13; BEFORE_ADD_LIQUIDITY = 1 << 11;
```

地址必须通过 `Hooks.validateHookPermissions`。Factory 构造用 `new MarmotHook{salt: hookSalt}(address(this))`。部署脚本：

1. 预计算 Factory 地址（deployer nonce 或 CREATE2）。
2. `HookMiner.find` 使 `CREATE2(factory, salt, hookInitcode)` 的地址低 14 bit = FLAGS。
3. 把 `hookSalt` 传入 Factory 构造。

`beforeInitialize`：仅当 `msg.sender`（PoolManager 视角的 locker/initializer）对应 `factory.isCurve(curve)` 且 `key.hooks==this` 且 `{currency0,currency1}` 为 `{quoteToken, curve.token()}`。否则 revert `UnauthorizedInitialize`。

`beforeAddLiquidity`：若对应曲线 `status != Migrated`，仅该曲线可加；`Migrated` 后 **允许任意人加**（加深市场）。曲线 full-range 仓位不提供 decrease。

**不要在 `createToken` 时 initialize。** 空池 sqrtPrice 在毕业 AllReserves 之前未知。

#### `migrate()`（permissionless，`nonReentrant`）

```mermaid
sequenceDiagram
  participant T as Caller
  participant C as BondingCurve
  participant H as MarmotHook
  participant PM as PoolManager
  participant Q as USDC
  participant Tok as Token

  T->>C: migrate()
  C->>C: require Graduated; status=Migrating
  C->>PM: unlock(abi.encode(MigrateData))
  PM->>C: unlockCallback
  C->>C: PoolKey 排序 currencies; fee=10000; tickSpacing=200; hooks=H
  C->>PM: initialize(key, sqrtPriceX96)
  Note over H: beforeInitialize 只允许本曲线
  C->>PM: modifyLiquidity(full range, liquidity)
  Note over H: beforeAddLiquidity 只允许本曲线（未 Migrated）
  C->>Q: transfer(PM, amount0 or 1)
  C->>Tok: transfer(PM, other)
  C->>PM: settle both
  C->>C: reserveQuote=0; reserveToken=0; status=Migrated
  C-->>T: poolId, liquidity
```

规范步骤：

1. `require(status == Graduated)`。无 `migrationMode` 字段。Pause 不阻断。
2. `status = Migrating`。
3. `quoteLP = reserveQuote`；`tokenLP = reserveToken`（AllReserves）。`require(quote.balanceOf(this) >= quoteLP + feeAccrued)`。
4. 构造 `PoolKey`：
   - `currency0`, `currency1` = sort(`quoteToken`, `token`)
   - `fee = 10000`（V4 单位：hundredths of a bip → **1% lpFee**）
   - `tickSpacing = 200`
   - `hooks = marmotHook`
5. `sqrtPriceX96`：设 `amount0/amount1` 为对应 currency 的 AllReserves raw。
   `sqrtPriceX96 = uint160(mulDiv(sqrt(amount1), 2^96, sqrt(amount0)))`（price=amount1/amount0）。用 v4-core/`TickMath` 与 `FixedPoint96`。测试两种地址序（quote&lt;token 与反向）。
6. 曲线实现 `IUnlockCallback`。仅 `msg.sender==poolManager` 可进 `unlockCallback`。
7. Callback 内：
   - `initialize(key, sqrtPriceX96)`。若已初始化：hook 应已挡住外人；若仍已初始化则 revert `PoolAlreadyInitialized`（不接受外人价格）。
   - `tickLower = TickMath.minUsableTick(200)`（=-887200）；`tickUpper = maxUsableTick(200)`（=887200）。
   - `liquidity = LiquidityAmounts.getLiquidityForAmounts(sqrtPriceX96, sqrt(tickLower), sqrt(tickUpper), amount0, amount1)`。
   - `modifyLiquidity`：position owner = 曲线（`msg.sender` to PoolManager = 曲线）。**不** mint PositionManager NFT。曲线 **不实现** `decreaseLiquidity` / `collect`。
   - `sync` + 将 USDC/token `transfer` 到 PoolManager + `settle`。未消耗的 dust **留在曲线**，禁止为凑整数而改变比例。验收：各侧 unused &lt; `max(1e4 raw, reserve/1e6)`（18dp 上约 1e-6 相对或 1e4 wei）。
8. `reserveQuote=0`；`reserveToken=0`；`feeAccrued` 保留；`status=Migrated`；emit `Migrated(poolId, liquidity, sqrtPriceX96, unusedQuote, unusedToken)`。

`Migrated` 后可 `collectDust`（任何人）把剩余 quote/token 推到 `feeRecipient`。

#### 威胁替换（原 V2 pair dust）

| 威胁 | 缓解 |
| --- | --- |
| 敌对 `initialize` 同一 PoolKey | hook `beforeInitialize` 仅本曲线 |
| 敌对 **另一** PoolKey（hooks=0） | 不同池；官方池=hooked；转账锁使毕业前真 token 进不了假池 |
| hook 地址 flags 不符 | 部署 `validateHookPermissions`；测试挖盐 |
| `unlock` 重入 | 曲线 `nonReentrant` + PoolManager lock |
| currency 顺序错误 | mock 两种地址序 |
| 毕业前转账到假池 | `_update` 仅允许与曲线互转直到 `Migrated` |

`collectForMigration`：仍要 `MIGRATOR_ROLE` + `Graduated`；主网不授角色。CEI：先 `Migrated`+清储备再转 USDC/token。

`rescueGraduation`：EOA admin，`Graduated && timestamp >= graduatedAt+24h`，**与是否已授 MIGRATOR 无关**。同一 CEI。用于 hook/PoolManager 故障。

---

### 权限

Factory：`AccessControlDefaultAdminRules`（EOA 双步移交）。**不要** timelock。密钥丢失 = 丢 `rescue` / 参数权；写入运维 runbook。

| Role | 函数 | 主网 |
| --- | --- | --- |
| `DEFAULT_ADMIN_ROLE` | `setImplementations`、`rescueGraduation`、授角色 | 部署 EOA |
| `PAUSER_ROLE` | pause/unpause | 可同 EOA |
| `FEE_SETTER_ROLE` | `setFeeParams`、`setFeeRecipient` | feeBps 仅未来币；recipient 现读 |
| `PARAM_SETTER_ROLE` | `setCurveParams`、`setV4Addresses` | 仅未来币 |
| `MIGRATOR_ROLE` | `collectForMigration` | **Deploy 不授予** |

无 `liquidityPolicy`。`setV4Addresses(poolManager, hook)`：非零；`hook.factory()==this`。quoteToken **构造后不可换**。

---

### 安全（增量）

保留：CEI、ReentrancyGuard（含 migrate/rescue/collect/unlockCallback 入口）、minOut、整数曲线、转账锁、24h rescue、live feeRecipient、无 UUPS、metadata 上限、禁止 Solana 测试密钥。

新增：USDC `SafeERC20`；买路径无 native refund；V4 hook 门控；dust 不乱送。

---

## API / Interface Changes

```solidity
pragma solidity ^0.8.28;

interface IMarmotFactory {
    struct CreateParams {
        string name;            // 1..32 bytes
        string symbol;          // 1..16
        string uri;             // 0..256
        bytes32 salt;
        uint256 minTokensOut;
        uint256 firstBuyQuoteIn; // USDC raw，含 fee；0 = 无首购
    }

    struct Params {
        uint256 graduationQuote; // 8888 * 10**quoteDecimals
        uint256 totalSupply;     // 1e9 ether
        uint256 maxSellAmount;
        uint16 feeBps;           // default 200, max 1000
        uint256 creationFee;     // USDC raw
        address feeRecipient;
        address quoteToken;
        address poolManager;
        address hook;
        uint8 quoteDecimals;     // 6 or 18, immutable from quoteToken
    }

    event TokenCreated(
        address indexed creator,
        address indexed token,
        address indexed curve,
        string name,
        string symbol,
        string uri,
        uint256 totalSupply,
        uint256 curveQuoteIn,
        uint256 tokensBought,
        uint256 fee
    );
    event FeeParamsUpdated(uint16 feeBps, uint256 creationFee);
    event FeeRecipientUpdated(address indexed previous, address indexed current);
    event CurveParamsUpdated(uint256 graduationQuote, uint256 totalSupply, uint256 maxSellAmount);
    event V4AddressesUpdated(address poolManager, address hook);
    event ImplementationsUpdated(address tokenImpl, address curveImpl);
    event GlobalPause(bool paused);
    event CreationFeesCollected(address indexed recipient, uint256 amount);

    function createToken(CreateParams calldata p) external returns (address token, address curve);
    function predictAddresses(address creator, bytes32 salt) external view returns (address token, address curve);
    function isCurve(address curve) external view returns (bool);
    function quoteToken() external view returns (address);
    function feeRecipient() external view returns (address);
    function params() external view returns (Params memory);
    function paused() external view returns (bool);

    function setFeeParams(uint16 feeBps, uint256 creationFee) external;
    function setFeeRecipient(address recipient) external;
    function setCurveParams(uint256 graduationQuote, uint256 totalSupply, uint256 maxSellAmount) external;
    function setV4Addresses(address poolManager, address hook) external;
    function setImplementations(address tokenImpl, address curveImpl) external;
    function pause() external;
    function unpause() external;
    function collectCreationFees() external returns (uint256 amount);
    function rescueGraduation(address curve, address to) external;
}

interface IMarmotBondingCurve {
    struct CurveInit {
        address token;
        address creator;
        address quoteToken;
        address poolManager;
        address hook;
        uint256 graduationQuote;
        uint256 maxSellAmount;
        uint16 feeBps;
        uint8 quoteDecimals;
    }

    event Trade(
        address indexed trader,
        address indexed token,
        address indexed curve,
        bool isBuy,
        uint256 quoteAmount,
        uint256 tokenAmount,
        uint256 fee,
        uint256 reserveQuoteAfter,
        uint256 reserveTokenAfter,
        address recipient
    );
    event Graduated(address indexed token, address indexed curve, uint256 reserveQuote, uint256 reserveToken);
    event Migrated(
        address indexed token,
        address indexed curve,
        bytes32 poolId,
        uint256 quoteToLp,
        uint256 tokenToLp,
        uint128 liquidity,
        uint160 sqrtPriceX96,
        uint256 unusedQuote,
        uint256 unusedToken
    );

    function initialize(CurveInit calldata i) external;
    function buy(address recipient, uint256 quoteIn, uint256 minTokensOut) external returns (uint256 tokensOut);
    function buyFor(address payer, address recipient, uint256 quoteIn, uint256 minTokensOut)
        external
        returns (uint256 tokensOut); // onlyFactory
    function sell(uint256 tokenAmount, uint256 minQuoteOut, address recipient) external returns (uint256 quoteNet);
    function quoteBuy(uint256 quoteIn)
        external
        view
        returns (uint256 curveIn, uint256 fee, uint256 tokensOut, bool graduates, uint256 refund);
    function quoteSell(uint256 tokenIn)
        external
        view
        returns (uint256 quoteGross, uint256 fee, uint256 quoteNet);
    function migrate() external returns (bytes32 poolId, uint128 liquidity);
    function collectFees() external returns (uint256 amount);
    function collectDust() external;
    function collectForMigration(address to) external;
    function rescueFromFactory(address to) external;
    function unlockCallback(bytes calldata data) external returns (bytes memory);
    function transfersEnabled() external view returns (bool);
    function status() external view returns (uint8); // 0 Active 1 Graduated 2 Migrating 3 Migrated
}

interface IMarmotToken {
    function initialize(string calldata name_, string calldata symbol_, string calldata uri_, address curve_, uint256 totalSupply_) external;
    function tokenURI() external view returns (string memory);
    function curve() external view returns (address);
    function factory() external view returns (address);
}
```

`initialize(CurveInit)`：`reserveToken = token.balanceOf(this)`；`require(reserveToken == token.totalSupply() && reserveToken > 0)`。**禁止**读 `factory.params().totalSupply`。mint-then-init。`quoteDecimals` 必须等于 `IERC20Metadata(quoteToken).decimals()`。

错误（增量）：`ZeroAmount`、`Slippage`、`InvalidTradeStatus`、`NotGraduated`、`PairAlreadySeeded` **删除**、`PoolAlreadyInitialized`、`UnauthorizedInitialize`、`DexMismatch` 改为 `V4ConfigInvalid`、`FeeTooHigh`（>1000）、`MetadataTooLong`、`TransferRestricted`、`RescueNotReady`、`InvalidQuoteDecimals`。

---

## Data Model

Token：业务 `_uri`/`factory`/`curve` 从 slot 0；OZ ERC-7201 存 name/balances/Permit。`_update`：`Migrated` 前仅 `from/to==curve` 或 mint。

Curve 业务字段：`factory, token, creator, quoteToken, poolManager, hook, reserveQuote, reserveToken, feeAccrued, graduationQuote, maxSellAmount, graduatedAt, feeBps, quoteDecimals, status`。无 WETH/router、无 salt、无 liquidityPolicy。

Factory：`Params`、implementations、`tokenInfo`、`isCurve`、`paused`、`tokensCreated`、`creationFeeAccrued`、`hookSalt` 结果地址。无 native refund flag。

---

## Alternatives Considered

1. clone vs god-contract → **clone**。
2. 整数闭式 vs x*y=k vs 查表 → **闭式 mulDiv**。
3. 不可升级 vs UUPS → **不可升级 + 一次性 setHook/impl**。
4. decimals 18 vs 9 → **18**。
5. native 报价 vs USDC → **USDC（产品决议）**。
6. V2 pair-empty vs V4 hook → **V4（产品决议）**。
7. OZ upgradeable ERC-20 vs 自研 → **OZ 5.2 upgradeable**。
8. PriceMatch vs AllReserves → **AllReserves，v1 删除 PriceMatch ABI**。

---

## Observability

事件：`TokenCreated`、`Trade`（`quoteAmount`）、`Graduated`、`Migrated`（`poolId`）。告警：Graduated 后 3 分钟未 Migrated；`rescueGraduation` 立即 page。

---

## Rollout

1. 脚手架 + v4-core 钉 commit。
2. BSC testnet / Robinhood testnet 各部署（testnet PoolManager 以官方 deployments 为准，缺则 skip fork）。
3. 试运行：零首购；小额 USDC 买；`quoteBuy.graduates==true` 的 quoteIn（18dp：`9065760000000000000000`）毕业并 `migrate`。
4. Fork BSC **与** Robinhood。
5. 主网：EOA admin；**不授** `MIGRATOR_ROLE`；`creationFee=0` 直到另发参数。
6. 回滚 = pause + 前端下线。Active 无抽储备。毕业失败 24h 后 EOA rescue。

### 分阶段

| 阶段 | 完成定义 |
| --- | --- |
| 0 文档 | 本文 rev. 4 |
| 1 Math | 8888 向量 q6+q18 `assertEq`；intense 10k roundtrip ≤ 2 |
| 2 Token | upgradeable + 转账锁 |
| 3 Factory+Curve | USDC buy/sell，200 bps 冻结 |
| 4 权限 | roles、pause、USDC collect |
| 5 Hook+V4 | migrate unlock；两种 currency 序；dust |
| 6 不变量 + 双链 fork | RPC 缺则 skip |
| 7 Deploy | 双脚本；挖 hook salt；不授 MIGRATOR |

---

## Testing

- Math：harness；`curve_vectors_q18.json` / `q6.json`；0→8888 剩余锁死；`buy(8888 USDC)` 不毕业。
- Curve：USDC mock 6dp 与 18dp；截断 refund USDC；`9065.76` USDC 毕业。
- Factory：非 payable；连续两笔 USDC `creationFee`。
- Hook：敌对 initialize revert；毕业前他人 addLiquidity revert；毕业后他人可加。
- Migration：AllReserves unused 界限；重入 unlock。
- ForkBsc / ForkRobinhood：真实 PoolManager；缺 RPC skip。

---

## Deployment

`DeployBsc.s.sol` / `DeployRobinhood.s.sol`：`quoteToken`、`poolManager`、`admin` EOA、`hookSalt`。Factory 构造内 CREATE2 hook。校验 `quote.decimals()`。`feeBps=200`，`graduationQuote=8888*10**d`，`creationFee=0`，**不** `grantRole(MIGRATOR)`。

---

## 源站问题 → EVM

| 源站 | EVM |
| --- | --- |
| f64 | 整数 ×8888/59 |
| SOL 内盘 | **BSC USDT / Robinhood USDG** |
| 0.02% | **200 bps** |
| 59 SOL | **8888 USDC** |
| 运维链下加池 | **V4 链上 migrate** |
| 首购免费 | 同买收费 |
| 自由转账 | `Migrated` 前仅曲线 |

---

## Open Questions

**1–9 已决议**（见文首 Product decisions）。残留配置，不挡 ABI：

- V4 `lpFee=10000`（1%）与 `tickSpacing=200` 为工程默认，产品可事后确认但不改 v1 ABI 形状。
- 主网 `creationFee` 报价稳定币数值（测试 0）。

---

## Key Decisions

1. **Foundry 0.8.28 + OZ 5.2 双包 + v4-core/periphery 钉 commit。** Token/Curve 用 upgradeable init；Factory 非 upgradeable。
2. **每币 Token+Curve EIP-1167 clone；每 Factory 一个 MarmotHook（CREATE2 挖盐）。**
3. **Token 18 decimals，供给 10 亿。**
4. **报价资产为链上 USD 稳定币，非 native。** BSC = USDT，Robinhood = USDG。buy/sell/create 均 `transferFrom`。gas 为链 native。
5. **毕业 8888 USDC。** `B=226644/59`，`K=29200000000×8888/59`，精确 `K59/B_NUM/59` 公式。T(0,G) 对齐旧 T(0,59) 整数。
6. **手续费默认 200 bps，上限 1000。** `splitBuyValue` 先 `curveIn` 再 `fee`。首购同买。
7. **从空池毕业 quoteIn（200 bps）= 1.02 × 8888 USDC**：18dp `9065760000000000000000`；6dp `9065760000`。转 8888 USDC **不**毕业。
8. **AllReserves only。** 无 `liquidityPolicy`。约 20.36% DEX 溢价接受。
9. **毕业 = Uniswap V4 hooked pool。** `lpFee=10000`，`tickSpacing=200`，full-range，仓位在曲线上不可减。不用 V2、不用 PositionManager NFT、不用 `addLiquidityETH`。
10. **不在 create 时 initialize 池。** migrate 内 initialize + modifyLiquidity。
11. **Hook：`BEFORE_INITIALIZE | BEFORE_ADD_LIQUIDITY`。** 毕业前仅曲线 initialize/add；之后允许他人 add。
12. **`Migrated` 前 ERC-20 仅与曲线互转。**
13. **目标链仅 BSC(56) 与 Robinhood(4663)。** 独立部署。BSC quote 默认 Binance-Peg USDT 18dp；Robinhood quote 默认 USDG 6dp。
14. **Admin EOA + AccessControlDefaultAdminRules。** 无强制 timelock。主网不授 `MIGRATOR_ROLE`。
15. **`creationFee` 报价稳定币，测试 0。** Factory 非 payable。
16. **mint-then-init；`reserveToken == token.totalSupply() && >0`。**
17. **强制 minOut；无 deadline；ReentrancyGuard；24h mode-agnostic rescue。**
18. **feeRecipient 现读；poolManager/hook/feeBps/G 拷贝在曲线上。**
19. **元数据不可变 + 长度 32/16/256。**
20. **不映射 SPL；无前端/V2。**

（旧 KD「59 ether / 2 bps / Pancake / pair.totalSupply / payable buy」作废。）

---

## References

- `D:\anchor\marmot\programs\marmot\src\lib.rs`
- Uniswap v4-core Hooks / PoolManager / TickMath
- BSC PoolManager `0x28e2Ea090877bF75740558f6BFB36A5ffeE9e9dF`
- Robinhood 4663 deployments：`https://github.com/Uniswap/contracts/blob/main/deployments/4663.md`
- Robinhood Chain：`https://docs.robinhood.com/chain/connecting`
- BSC USDT `0x55d398326f99059fF775485246999027B3197955`
- Robinhood USDG `0x5fc5360D0400a0Fd4f2af552ADD042D716F1d168`

---

## PR Plan

### PR 1 — Foundry 脚手架

- **Title:** `chore: bootstrap Foundry, OZ 5.2, v4-core remappings`
- **Files:** `foundry.toml`（四 RPC）、remappings、CI、docs 副本、AGENTS.md 链/USDC/V4 更正
- **Deps:** 无
- **Changes:** 安装 OZ 双包 + `uniswap/v4-core` + `v4-periphery`（钉 commit）。无业务逻辑。

### PR 2 — BondingCurveMath（8888 USDC）

- **Title:** `feat: 8888 USDC integer curve math (6- and 18-dec quote)`
- **Files:** `BondingCurveMath.sol`、harness、`curve_vectors_q18.json`、`curve_vectors_q6.json`
- **Deps:** PR 1
- **Changes:** `tokensOut`/`quoteOut` 含 `quoteDecimals`。锁 0→1/100/8888 与剩余。intense 10k roundtrip ≤ 2。默认 256 **不算**完成。

### PR 3 — MarmotToken

- **Title:** `feat: MarmotToken upgradeable ERC-20 clone`
- **Files:** `MarmotToken.sol`、接口、测试
- **Deps:** PR 1
- **Changes:** upgradeable init、Permit、转账锁、decimals=18。

### PR 4 — Factory + Curve USDC 买卖

- **Title:** `feat: USDC buy/sell with 200 bps inclusive fee`
- **Files:** Factory、Curve、错误、测试、MockERC20
- **Deps:** PR 2, PR 3
- **Changes:** **冻结** `quoteIn` 含 fee、200 bps、`buy`/`buyFor`/`quoteBuy`。非 payable。`8888e18` 不毕业；`9065760000000000000000` 毕业。`CurveInit` 含 quoteToken/poolManager/hook。migrate stub。

### PR 5 — 角色与 USDC 收取

- **Title:** `feat: roles, pause, USDC fee collection`
- **Files:** AccessControlDefaultAdminRules setter、`collectFees`、`collectCreationFees`
- **Deps:** PR 4
- **Changes:** 不改 split 公式。主网脚本仍不授 MIGRATOR（本 PR 可测该函数）。

### PR 6 — MarmotHook + V4 migrate

- **Title:** `feat: Uniswap V4 hooked AllReserves graduation`
- **Files:** `MarmotHook.sol`、`migrate`/`unlockCallback`、`MarmotHook.t.sol`、`MarmotMigration.t.sol`
- **Deps:** PR 5
- **Changes:** 挖盐、initialize+full-range `modifyLiquidity`、两种 currency 序、dust、转账解锁、rescue CEI。无 V2。

### PR 7 — 不变量与双链 fork

- **Title:** `test: invariants and BSC+Robinhood V4 forks`
- **Files:** `Invariants.t.sol`、`ForkBsc.t.sol`、`ForkRobinhood.t.sol`
- **Deps:** PR 6
- **Changes:** RPC 缺 skip。捐赠 token 不进 LP。

### PR 8 — 双链部署脚本

- **Title:** `chore: DeployBsc and DeployRobinhood, EOA admin, no MIGRATOR`
- **Files:** `script/DeployBsc.s.sol`、`DeployRobinhood.s.sol`、`MineHookSalt.s.sol`、`.env.example`
- **Deps:** **PR 7**
- **Changes:** 参数对齐 KD。BSC 默认 USDT，Robinhood 默认 USDG。不 `grantRole(MIGRATOR_ROLE)`。
