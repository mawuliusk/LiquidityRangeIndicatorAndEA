//+------------------------------------------------------------------+
//|                                          LiquidityRangeEA.mq5    |
//|                           Copyright 2026, Mawuli Kwame Mensah    |
//|                                             https://www.mql5.com |
//+------------------------------------------------------------------+
#property copyright "Copyright 2026, Mawuli Kwame Mensah"
#property link      "https://www.mql5.com"
#property version   "1.00"
#property description "Liquidity range trader."
#property description "Backfills ranges from history, detects entry POIs live,"
#property description "trades the -25%..50% band with a 1.5 RR floor."

//--- shared engine (canonical include tree)
#include <Blood/LiquidityRange/LREngine.mqh>

//+------------------------------------------------------------------+
//| Instruments                                                      |
//+------------------------------------------------------------------+
input group "Instruments"
input string InpSymbols         = "Volatility 10 Index,Volatility 10 (1s) Index,Volatility 25 (1s) Index,Volatility 25 Index,Volatility 30 Index,Volatility 30 (1s) Index,Volatility 50 Index,Volatility 50 (1s) Index"; // Symbols to trade (comma separated)
input string InpTradeTimeframes = "M2,M3,M5";        // Timeframes to analyse, enter and manage (comma separated, lowest first)
input string InpHTFTimeframes   = "H1,H4";           // Higher timeframes for the directional bias (empty = disabled)
input int    InpBackfillBars    = 2000;              // History bars used to rebuild ranges at start

//+------------------------------------------------------------------+
//| Range detection (same rules as the indicator)                    |
//+------------------------------------------------------------------+
input group "Range detection"
input double InpMinWickRatio           = 0.05;       // Minimum wick ratio of a candle (0.1 = 10%)
input double InpMinRangePoints         = 0.0;        // Minimum candle range in points (0 = off)
input int    InpMaxGapCandles          = 5;          // Max candles between wick and confirmation
input int    InpMinConfirmationCandles = 9;          // Min candles after POI before a liquidity grab counts
input int    InpMaxConfirmationCandles = 13;         // Max candles used to extend the range border

//+------------------------------------------------------------------+
//| Entry                                                            |
//+------------------------------------------------------------------+
input group "Entry"
input double InpRRLevelPct      = 75.0;              // RR is measured to this range level (%)
input double InpMinRR           = 1.5;               // Minimum risk/reward to accept a trade
input double InpSLBufferPoints  = 0.0;               // Extra stop buffer beyond the entry POI (points)

//+------------------------------------------------------------------+
//| Risk                                                             |
//+------------------------------------------------------------------+
input group "Risk"
input double InpRiskPercent            = 2.0;        // Target risk per trade (% of basis)
input double InpMaxRealizedRiskPercent = 4.0;        // Hard cap on realized risk (% of basis)
input bool   InpRiskOnBalance          = true;       // Risk basis: true = balance, false = equity
input long   InpMagic                  = 20261116;   // Magic number
input int    InpMaxAttemptsPerRange    = 3;          // Failed attempts before a range is cancelled

//+------------------------------------------------------------------+
//| Trade management                                                 |
//+------------------------------------------------------------------+
input group "Trade management"
input double InpBE_RR           = 1.0;               // Break-even: minimum risk/reward reached
input double InpBE_LevelPct     = 75.0;              // Break-even: range level that must be reached (%)
input double InpTrailStepPct    = 25.0;              // Trail: stop advances one step per this many % of range
input int    InpExitPOICount    = 2;                 // Opposite POIs after 100% that close the trade

//+------------------------------------------------------------------+
//| HTF bias                                                         |
//+------------------------------------------------------------------+
input group "HTF bias"
input double InpHTFBiasFromPct = -60.0;              // Bias band floor, trade direction (%; -60 = 60% beyond the origin)
input double InpHTFBiasToPct   = 100.0;              // Bias band ceiling, trade direction (%; 100 = far border)

//+------------------------------------------------------------------+
//| Display                                                          |
//+------------------------------------------------------------------+
input group "Display"
input bool  InpShowPendingRanges = true;             // Draw pending (unconfirmed) ranges
input bool  InpFilterOverlaps    = true;             // Filter overlapping ranges, keep the strongest
input int   InpOverlapCandles    = 3;                // Max candle overlap allowed when filtering (0 = strict)
input int   InpDrawHistoryBars   = 0;                // Draw ranges from the last N bars only (0 = all)
input color InpBuyRangeColor     = clrDodgerBlue;    // Buy range colour (chart timeframe)
input color InpSellRangeColor    = clrCrimson;       // Sell range colour (chart timeframe)
input color InpPaleBuyColor      = clrSkyBlue;       // Buy range colour (higher timeframes)
input color InpPaleSellColor     = clrLightPink;     // Sell range colour (higher timeframes)
input color InpLTFOverlayColor   = clrGray;          // Colour for lower timeframes

//+------------------------------------------------------------------+
//| Behaviour                                                        |
//+------------------------------------------------------------------+
input group "Behaviour"
input bool InpTradeEnabled = true;                   // Master trading switch
input bool InpDrawRanges   = true;                   // Draw tracked ranges
input bool InpSendAlerts   = true;                   // Send push notifications
input bool InpVerboseLog   = false;                  // Log entry candidates and rejection reasons

//+------------------------------------------------------------------+
//| Build engine settings from the inputs                            |
//+------------------------------------------------------------------+
void BuildSettings(LRSettings &s)
{
   ZeroMemory(s);

   s.backfillBars    = InpBackfillBars;
   s.minWickRatio    = InpMinWickRatio;
   s.minRangePoints  = InpMinRangePoints;
   s.maxGap          = InpMaxGapCandles;
   s.minConf         = InpMinConfirmationCandles;
   s.maxConf         = InpMaxConfirmationCandles;
   s.rrLevelPct      = InpRRLevelPct;
   s.minRR           = InpMinRR;
   s.slBufferPoints  = InpSLBufferPoints;
   s.riskPct         = InpRiskPercent;
   s.maxRiskPct      = InpMaxRealizedRiskPercent;
   s.riskBasisBalance = InpRiskOnBalance;
   s.magic           = InpMagic;
   s.maxAttempts     = InpMaxAttemptsPerRange;
   s.beRR            = InpBE_RR;
   s.beLevelPct      = InpBE_LevelPct;
   s.trailStepPct    = InpTrailStepPct;
   s.exitPOICount    = InpExitPOICount;
   s.biasFromPct     = InpHTFBiasFromPct;
   s.biasToPct       = InpHTFBiasToPct;
   s.verbose         = InpVerboseLog;
   s.tradeEnabled    = InpTradeEnabled;
   s.draw            = InpDrawRanges;
   s.alerts          = InpSendAlerts;

   s.buyColor        = InpBuyRangeColor;
   s.sellColor       = InpSellRangeColor;
   s.paleBuyColor    = InpPaleBuyColor;
   s.paleSellColor   = InpPaleSellColor;
   s.ltfColor        = InpLTFOverlayColor;
   s.showPending     = InpShowPendingRanges;
   s.filterOverlaps  = InpFilterOverlaps;
   s.overlapCandles  = InpOverlapCandles;
   s.drawHistoryBars = InpDrawHistoryBars;
}

//+------------------------------------------------------------------+
//| OnInit                                                           |
//+------------------------------------------------------------------+
int OnInit()
{
   if(InpMinWickRatio <= 0.0 || InpMinWickRatio >= 1.0)
   {
      Print("MinWickRatio must be between 0 and 1");
      return INIT_PARAMETERS_INCORRECT;
   }
   if(InpMaxGapCandles < 0 || InpMinConfirmationCandles < 1)
   {
      Print("Invalid confirmation parameters");
      return INIT_PARAMETERS_INCORRECT;
   }
   if(InpMaxConfirmationCandles < InpMinConfirmationCandles)
   {
      Print("MaxConfirmationCandles must be >= MinConfirmationCandles");
      return INIT_PARAMETERS_INCORRECT;
   }
   if(InpBackfillBars < InpMaxConfirmationCandles + 20)
   {
      Print("BackfillBars too low. Minimum: ", InpMaxConfirmationCandles + 20);
      return INIT_PARAMETERS_INCORRECT;
   }
   if(InpRiskPercent <= 0.0 || InpMaxRealizedRiskPercent < InpRiskPercent)
   {
      Print("Invalid risk percentages");
      return INIT_PARAMETERS_INCORRECT;
   }
   if(InpMaxAttemptsPerRange < 1)
   {
      Print("MaxAttemptsPerRange must be at least 1");
      return INIT_PARAMETERS_INCORRECT;
   }
   if(InpBE_RR < 0.0)
   {
      Print("BE_RR cannot be negative");
      return INIT_PARAMETERS_INCORRECT;
   }
   if(InpBE_LevelPct <= 0.0 || InpBE_LevelPct > 125.0)
   {
      Print("BE_LevelPct must be in (0, 125]");
      return INIT_PARAMETERS_INCORRECT;
   }
   if(InpTrailStepPct <= 0.0 || InpTrailStepPct > 125.0)
   {
      Print("TrailStepPct must be in (0, 125]");
      return INIT_PARAMETERS_INCORRECT;
   }
   if(InpExitPOICount < 1)
   {
      Print("ExitPOICount must be at least 1");
      return INIT_PARAMETERS_INCORRECT;
   }
   if(InpRRLevelPct <= 0.0 || InpRRLevelPct > 125.0)
   {
      Print("RRLevelPct must be in (0, 125]");
      return INIT_PARAMETERS_INCORRECT;
   }
   if(InpOverlapCandles < 0 || InpDrawHistoryBars < 0)
   {
      Print("OverlapCandles and DrawHistoryBars cannot be negative");
      return INIT_PARAMETERS_INCORRECT;
   }
   if(InpHTFBiasFromPct >= InpHTFBiasToPct)
   {
      Print("HTF bias band: From must be lower than To (e.g. -25 and 100)");
      return INIT_PARAMETERS_INCORRECT;
   }
   if(InpHTFBiasFromPct < -125.0 || InpHTFBiasToPct > 125.0)
   {
      Print("HTF bias band must stay within -125..125");
      return INIT_PARAMETERS_INCORRECT;
   }

   LRSettings s;
   BuildSettings(s);

   //--- environment checks: these are the three classic reasons nothing trades
   if(!TerminalInfoInteger(TERMINAL_TRADE_ALLOWED))
      Print("[LiquidityRange] WARNING: AutoTrading is OFF in the terminal toolbar");
   if(!MQLInfoInteger(MQL_TRADE_ALLOWED))
      Print("[LiquidityRange] WARNING: 'Allow Algo Trading' is OFF in this EA's properties");
   if(!AccountInfoInteger(ACCOUNT_TRADE_ALLOWED))
      Print("[LiquidityRange] WARNING: trading is disabled for this account");

   if(!LR_EngineInit(s, InpSymbols, InpTradeTimeframes, InpHTFTimeframes))
      return INIT_FAILED;

   LR_PanelInit();

   LR_Log(StringFormat("trading %s (the panel toggle overrides InpTradeEnabled)",
                       g_cfg.tradeEnabled ? "ENABLED" : "DISABLED"));
   LR_Log(StringFormat("drawing %s, pending %s, overlap filter %s",
                       g_cfg.draw ? "ENABLED" : "DISABLED",
                       g_cfg.showPending ? "on" : "off",
                       g_cfg.filterOverlaps ? "on" : "off"));
   LR_Log(StringFormat("entry: RR measured to %g%% (min %.2f); trail step %g%% from %g%%; exit on %d opposite POI(s)",
                       g_cfg.rrLevelPct, g_cfg.minRR,
                       g_cfg.trailStepPct, g_cfg.beLevelPct, g_cfg.exitPOICount));

   LR_DrawRanges();

   //--- the tester drives ticks itself; a 1s timer there only slows the run
   if(!LR_IsTester())
      EventSetTimer(1);

   return INIT_SUCCEEDED;
}

//+------------------------------------------------------------------+
//| OnDeinit                                                         |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
   EventKillTimer();
   LR_EngineDeinit();
}

//+------------------------------------------------------------------+
//| OnTick                                                           |
//+------------------------------------------------------------------+
void OnTick()
{
   LR_EngineTick();
}

//+------------------------------------------------------------------+
//| OnTimer - keeps multi-symbol work alive without ticks            |
//+------------------------------------------------------------------+
void OnTimer()
{
   LR_EngineTick();
}

//+------------------------------------------------------------------+
//| OnChartEvent - panel toggles                                     |
//+------------------------------------------------------------------+
void OnChartEvent(const int id, const long &lparam, const double &dparam, const string &sparam)
{
   if(id == CHARTEVENT_CLICK)
   {
      if(!g_panelReady)
         return;

      int x = (int)lparam;
      int y = (int)dparam;
      string action = "";

      bool toggled = g_panel.OnClick(x, y, action);
      if(toggled)
      {
         LR_SyncPanel();
         LR_DrawRanges();
         ChartRedraw();
      }
      return;
   }

   if(id == CHARTEVENT_MOUSE_MOVE)
   {
      if(!g_panelReady)
         return;
      g_panel.OnMouseMove((int)lparam, (int)dparam);
      return;
   }

   if(id == CHARTEVENT_CHART_CHANGE)
   {
      if(g_panelReady)
         g_panel.Reposition();
      LR_DrawRanges();
   }
}
