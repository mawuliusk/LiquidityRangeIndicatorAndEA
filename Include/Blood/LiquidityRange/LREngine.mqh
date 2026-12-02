//+------------------------------------------------------------------+
//| LREngine.mqh                                                     |
//| Range tracker, entry pipeline, trade management, persistence     |
//| and drawing for the LiquidityRange Expert Advisor.                |
//+------------------------------------------------------------------+
#ifndef LR_ENGINE_MQH
#define LR_ENGINE_MQH

#include "LRCommon.mqh"
#include "LRAnalyzer.mqh"
#include "LRTrade.mqh"
#include "LRDraw.mqh"
#include "UITogglePanel.mqh"

//+------------------------------------------------------------------+
//| Globals                                                          |
//+------------------------------------------------------------------+
LRSettings  g_cfg;
LRRange     g_ranges[];
int         g_rangeCount = 0;
LRTrade     g_trades[];
int         g_tradeCount = 0;

string      g_symbols[];
int         g_symbolCount = 0;
string      g_tfs[];
int         g_tfCount = 0;
string      g_htfs[];
int         g_htfCount = 0;

struct LRPair
{
   string          symbol;
   string          tfStr;
   ENUM_TIMEFRAMES tf;
   datetime        lastBarOpen;
   datetime        lastProcessed;
   bool            tradeable;      // false = display only (chart symbol/timeframe)
};

LRPair      g_pairs[];
int         g_pairCount = 0;
bool        g_drawDirty = false;

struct LRMeta
{
   string key;
   int    attempts;
   int    failures;
   bool   retired;
   bool   won;
};

LRMeta      g_meta[];
int         g_metaCount = 0;

const string LR_META_FILE  = "LR_EA_META.csv";
const string LR_TRADE_FILE = "LR_EA_TRADES.csv";

CTogglePanel g_panel;
bool g_panelReady = false;
int  g_btnTrade = -1;
int  g_btnDraw = -1;
int  g_btnAlerts = -1;

//+------------------------------------------------------------------+
//| Small lookups                                                    |
//+------------------------------------------------------------------+
int LR_FindRange(const string key)
{
   for(int i = 0; i < g_rangeCount; i++)
      if(g_ranges[i].key == key)
         return i;
   return -1;
}

void LR_AddRange(LRRange &r)
{
   ArrayResize(g_ranges, g_rangeCount + 1);
   g_ranges[g_rangeCount] = r;
   g_rangeCount++;
}

int LR_TradeFind(const ulong ticket)
{
   for(int i = 0; i < g_tradeCount; i++)
      if(g_trades[i].ticket == ticket)
         return i;
   return -1;
}

//+------------------------------------------------------------------+
//| Is a position from this range still open?                        |
//+------------------------------------------------------------------+
bool LR_RangeHasOpenTrade(const string key)
{
   if(key == "")
      return false;
   for(int i = 0; i < g_tradeCount; i++)
      if(g_trades[i].key == key)
         return true;
   return false;
}

void LR_TradeAdd(LRTrade &t)
{
   if(LR_TradeFind(t.ticket) >= 0)
      return;
   ArrayResize(g_trades, g_tradeCount + 1);
   g_trades[g_tradeCount] = t;
   g_tradeCount++;
}

void LR_TradeRemove(const int idx)
{
   if(idx < 0 || idx >= g_tradeCount)
      return;
   for(int i = idx; i < g_tradeCount - 1; i++)
      g_trades[i] = g_trades[i + 1];
   g_tradeCount--;
   ArrayResize(g_trades, g_tradeCount);
}

//+------------------------------------------------------------------+
//| Timeframe encoded in a range/trade key                           |
//+------------------------------------------------------------------+
string LR_TfFromKey(const string key)
{
   string parts[];
   if(StringSplit(key, '|', parts) < 2)
      return "";
   return parts[1];
}

//+------------------------------------------------------------------+
//| Any level of a trade's range scale                               |
//+------------------------------------------------------------------+
double LR_TradeLevel(const LRTrade &t, const double pct)
{
   if(!t.isBuy)
      return t.lvl0 - pct * t.height / 100.0;
   return t.lvl0 + pct * t.height / 100.0;
}

//+------------------------------------------------------------------+
//| Symbol/timeframe pair registry                                   |
//+------------------------------------------------------------------+
int LR_FindPair(const string symbol, const string tfStr)
{
   for(int i = 0; i < g_pairCount; i++)
      if(g_pairs[i].symbol == symbol && g_pairs[i].tfStr == tfStr)
         return i;
   return -1;
}

void LR_AddPair(const string symbol, const string tfStr,
                const ENUM_TIMEFRAMES tf, const bool tradeable)
{
   int i = LR_FindPair(symbol, tfStr);
   if(i >= 0)
   {
      if(tradeable)
         g_pairs[i].tradeable = true;
      return;
   }

   ArrayResize(g_pairs, g_pairCount + 1);
   g_pairs[g_pairCount].symbol        = symbol;
   g_pairs[g_pairCount].tfStr         = tfStr;
   g_pairs[g_pairCount].tf            = tf;
   g_pairs[g_pairCount].lastBarOpen   = 0;
   g_pairs[g_pairCount].lastProcessed = 0;
   g_pairs[g_pairCount].tradeable     = tradeable;
   g_pairCount++;
}

//+------------------------------------------------------------------+
//| Is this timeframe part of the HTF bias list?                     |
//+------------------------------------------------------------------+
bool LR_IsHTFTf(const string tfStr)
{
   for(int i = 0; i < g_htfCount; i++)
      if(g_htfs[i] == tfStr)
         return true;
   return false;
}

//+------------------------------------------------------------------+
//| Is this timeframe an entry (tradeable) timeframe?                |
//+------------------------------------------------------------------+
bool LR_IsEntryTf(const string tfStr)
{
   for(int i = 0; i < g_tfCount; i++)
      if(g_tfs[i] == tfStr)
         return true;
   return false;
}

//+------------------------------------------------------------------+
//| Bias-only range: an HTF that is not also an entry timeframe.     |
//| Such ranges are not subject to the formBars expiry.              |
//+------------------------------------------------------------------+
bool LR_IsBiasOnlyTf(const string tfStr)
{
   return (LR_IsHTFTf(tfStr) && !LR_IsEntryTf(tfStr));
}

//+------------------------------------------------------------------+
//| Range metadata (attempts / failures / retirement)                |
//+------------------------------------------------------------------+
int LR_MetaFind(const string key)
{
   for(int i = 0; i < g_metaCount; i++)
      if(g_meta[i].key == key)
         return i;
   return -1;
}

void LR_MetaStore(const LRRange &r)
{
   int i = LR_MetaFind(r.key);
   if(i < 0)
   {
      i = g_metaCount;
      ArrayResize(g_meta, g_metaCount + 1);
      g_metaCount++;
   }
   g_meta[i].key      = r.key;
   g_meta[i].attempts = r.attempts;
   g_meta[i].failures = r.failures;
   g_meta[i].retired  = r.retired;
   g_meta[i].won      = r.won;
}

void LR_ApplyMeta(LRRange &r)
{
   int i = LR_MetaFind(r.key);
   if(i < 0)
      return;
   r.attempts = g_meta[i].attempts;
   r.failures = g_meta[i].failures;
   r.retired  = g_meta[i].retired;
   r.won      = g_meta[i].won;
}

void LR_MetaLoad()
{
   g_metaCount = 0;
   ArrayResize(g_meta, 0);

   if(LR_IsTester())
      return;   // the tester must start clean: agent files survive between runs

   int h = FileOpen(LR_META_FILE, FILE_READ | FILE_TXT | FILE_ANSI);
   if(h == INVALID_HANDLE)
      return;

   while(!FileIsEnding(h))
   {
      string line = FileReadString(h);
      if(line == "")
         continue;
      string f[];
      if(StringSplit(line, ';', f) < 5)
         continue;

      int n = g_metaCount;
      ArrayResize(g_meta, n + 1);
      g_meta[n].key      = f[0];
      g_meta[n].attempts = (int)StringToInteger(f[1]);
      g_meta[n].failures = (int)StringToInteger(f[2]);
      g_meta[n].retired  = (f[3] == "1");
      g_meta[n].won      = (f[4] == "1");
      g_metaCount++;
   }
   FileClose(h);
}

void LR_MetaSave()
{
   if(LR_IsTester())
      return;   // no persistence in the tester: keeps runs reproducible

   int h = FileOpen(LR_META_FILE, FILE_WRITE | FILE_TXT | FILE_ANSI);
   if(h == INVALID_HANDLE)
   {
      LR_Log("cannot write metadata file");
      return;
   }
   for(int i = 0; i < g_metaCount; i++)
   {
      FileWrite(h, StringFormat("%s;%d;%d;%d;%d",
                g_meta[i].key, g_meta[i].attempts, g_meta[i].failures,
                g_meta[i].retired ? 1 : 0, g_meta[i].won ? 1 : 0));
   }
   FileClose(h);
}

//+------------------------------------------------------------------+
//| Open trade records (survive restarts)                            |
//+------------------------------------------------------------------+
void LR_TradesSave()
{
   if(LR_IsTester())
      return;

   int h = FileOpen(LR_TRADE_FILE, FILE_WRITE | FILE_TXT | FILE_ANSI);
   if(h == INVALID_HANDLE)
      return;

   for(int i = 0; i < g_tradeCount; i++)
   {
      FileWrite(h, StringFormat("%I64u;%s;%s;%d;%.8f;%.8f;%.8f;%.8f;%.8f;%.8f;%.8f;%I64d;%d;%d;%.8f;%.8f;%d;%d;%I64d;%.8f",
                g_trades[i].ticket, g_trades[i].key, g_trades[i].symbol,
                g_trades[i].isBuy ? 1 : 0, g_trades[i].entry, g_trades[i].sl,
                g_trades[i].tp, g_trades[i].priceTrail, g_trades[i].priceBE,
                g_trades[i].priceTrigger, g_trades[i].lvlTp,
                (long)g_trades[i].opened, g_trades[i].beDone ? 1 : 0,
                g_trades[i].tp2Done ? 1 : 0,
                g_trades[i].lvl0, g_trades[i].height,
                g_trades[i].cleared100 ? 1 : 0, g_trades[i].oppPOIs,
                (long)g_trades[i].clearTime, g_trades[i].oppLevel));
   }
   FileClose(h);
}

void LR_TradesLoad()
{
   g_tradeCount = 0;
   ArrayResize(g_trades, 0);

   if(LR_IsTester())
      return;   // never adopt tickets from a previous tester run

   int h = FileOpen(LR_TRADE_FILE, FILE_READ | FILE_TXT | FILE_ANSI);
   if(h == INVALID_HANDLE)
      return;

   while(!FileIsEnding(h))
   {
      string line = FileReadString(h);
      if(line == "")
         continue;
      string f[];
      if(StringSplit(line, ';', f) < 14)
         continue;

      LRTrade t;
      t.ticket = (ulong)StringToInteger(f[0]);
      t.key     = f[1];
      t.symbol  = f[2];
      t.isBuy   = (f[3] == "1");
      t.entry   = StringToDouble(f[4]);
      t.sl      = StringToDouble(f[5]);
      t.tp      = StringToDouble(f[6]);
      t.priceTrail   = StringToDouble(f[7]);
      t.priceBE      = StringToDouble(f[8]);
      t.priceTrigger = StringToDouble(f[9]);
      t.lvlTp   = StringToDouble(f[10]);
      t.opened  = (datetime)StringToInteger(f[11]);
      t.beDone  = (f[12] == "1");
      t.tp2Done = (f[13] == "1");

      t.lvl0       = (ArraySize(f) > 14) ? StringToDouble(f[14]) : 0.0;
      t.height     = (ArraySize(f) > 15) ? StringToDouble(f[15]) : 0.0;
      t.cleared100 = (ArraySize(f) > 16) ? (f[16] == "1") : false;
      t.oppPOIs    = (ArraySize(f) > 17) ? (int)StringToInteger(f[17]) : 0;
      t.clearTime  = (ArraySize(f) > 18) ? (datetime)StringToInteger(f[18]) : 0;
      t.oppLevel   = (ArraySize(f) > 19) ? StringToDouble(f[19]) : 0.0;

      LR_TradeAdd(t);
   }
   FileClose(h);
}

//+------------------------------------------------------------------+
//| Trade result of a closed position                                |
//+------------------------------------------------------------------+
double LR_PositionProfit(const ulong positionTicket)
{
   double sum = 0.0;
   if(!HistorySelectByPosition(positionTicket))
      return 0.0;

   int deals = HistoryDealsTotal();
   for(int i = 0; i < deals; i++)
   {
      ulong d = HistoryDealGetTicket(i);
      if(d == 0)
         continue;
      long entry = HistoryDealGetInteger(d, DEAL_ENTRY);
      if(entry != DEAL_ENTRY_OUT && entry != DEAL_ENTRY_OUT_BY)
         continue;
      sum += HistoryDealGetDouble(d, DEAL_PROFIT);
      sum += HistoryDealGetDouble(d, DEAL_SWAP);
      sum += HistoryDealGetDouble(d, DEAL_COMMISSION);
   }
   return sum;
}

//+------------------------------------------------------------------+
//| Exit price of a closed position (0 when unknown)                 |
//+------------------------------------------------------------------+
double LR_PositionOutPrice(const ulong positionTicket)
{
   if(!HistorySelectByPosition(positionTicket))
      return 0.0;

   int deals = HistoryDealsTotal();
   for(int i = 0; i < deals; i++)
   {
      ulong d = HistoryDealGetTicket(i);
      if(d == 0)
         continue;
      long entry = HistoryDealGetInteger(d, DEAL_ENTRY);
      if(entry != DEAL_ENTRY_OUT && entry != DEAL_ENTRY_OUT_BY)
         continue;
      return HistoryDealGetDouble(d, DEAL_PRICE);
   }
   return 0.0;
}

//+------------------------------------------------------------------+
//| Is there an EA position in this symbol/direction?                |
//+------------------------------------------------------------------+
bool LR_PositionExists(const string symbol, const bool isBuy, const bool lockWholeSymbol)
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong tk = PositionGetTicket(i);
      if(tk == 0 || !PositionSelectByTicket(tk))
         continue;
      if(PositionGetString(POSITION_SYMBOL) != symbol)
         continue;
      if(PositionGetInteger(POSITION_MAGIC) != g_cfg.magic)
         continue;
      if(lockWholeSymbol)
         return true;
      bool posBuy = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY);
      if(posBuy == isBuy)
         return true;
   }
   return false;
}

//+------------------------------------------------------------------+
//| Bias band of a range, in price terms, direction-aware            |
//+------------------------------------------------------------------+
void LR_BiasBand(const LRRange &r, double &lo, double &hi)
{
   double a = LR_PriceAt(r.lv, g_cfg.biasFromPct);
   double b = LR_PriceAt(r.lv, g_cfg.biasToPct);
   lo = (a < b ? a : b);
   hi = (a > b ? a : b);
}

//+------------------------------------------------------------------+
//| Advance one range using new bars only                            |
//+------------------------------------------------------------------+
void LR_EvalRange(LRRange &r, const MqlRates &data[])
{
   if(r.retired || ArraySize(data) < 3)
      return;

   int ci = LR_IndexByTime(data, r.confirmTime);
   if(ci <= 0)
      return;

   int newest = 1;
   int oldest;
   if(r.lastEval == 0)
      oldest = ci - 1;
   else
   {
      int idx = LR_IndexByTime(data, r.lastEval);
      oldest = (idx > 1 ? idx - 1 : newest);
   }

   //--- an HTF range used only for the bias must not expire on time: it stays
   //--- valid until the zone itself is lost. Its lifetime is the sentiment.
   //--- An entry range with an open position also stops ageing: the window
   //--- resumes when the trade closes, so a slow trade cannot retire the range
   //--- before its retry can happen.
   bool biasOnly    = LR_IsBiasOnlyTf(r.tfStr);
   bool timeLimited = (!biasOnly && !LR_RangeHasOpenTrade(r.key));

   if(oldest > ci - 1)
      oldest = ci - 1;
   if(oldest < newest)
      return;

   for(int j = oldest; j >= newest; j--)
   {
      // series order: index 0 is the newest bar, so bars AFTER the
      // confirmation have a SMALLER index than ci. Anything at or beyond ci
      // is the confirmation itself or older and must not be evaluated.
      if(j >= ci)
         continue;

      // window already closed: nothing further can matter
      if(timeLimited && r.grabbed && r.windowEnd > 0 && data[j].time >= r.windowEnd)
      {
         r.retired = true;
         r.lastEval = data[newest].time;
         return;
      }

      // liquidity grab (a wick is enough, at least minConf bars after confirm)
      if(!r.grabbed && (ci - j) >= g_cfg.minConf)
      {
         bool grab = r.isBuy ? (data[j].low < r.poiLow) : (data[j].high > r.poiHigh);
         if(grab)
         {
            r.grabbed  = true;
            r.grabTime = data[j].time;

            int poiIdx = LR_IndexByTime(data, r.poiTime);
            r.formBars = (poiIdx > j ? poiIdx - j : 1);
            if(r.formBars < 1)
               r.formBars = 1;
            r.windowEnd = r.grabTime + (datetime)(r.formBars * PeriodSeconds(r.tf));
         }
      }

      // termination: a close outside the range's zone.
      //   entry ranges : close beyond the far border
      //   bias ranges  : close outside the bias band (either side), so a deep
      //                  excursion below the origin side spends the range and
      //                  it cannot revive when price wanders back in
      bool lost;
      if(biasOnly)
      {
         double blo, bhi;
         LR_BiasBand(r, blo, bhi);
         lost = (data[j].close < blo || data[j].close > bhi);
      }
      else
         lost = r.isBuy ? (data[j].close > r.top) : (data[j].close < r.bottom);

      if(lost)
      {
         r.violated      = true;
         r.violationTime = data[j].time;
         r.retired       = true;
         r.lastEval      = data[newest].time;
         return;
      }
   }

   r.lastEval = data[newest].time;

   if(timeLimited && r.grabbed && !r.retired && r.windowEnd > 0 && TimeCurrent() >= r.windowEnd)
      r.retired = true;

   if(r.attempts >= g_cfg.maxAttempts)
      r.retired = true;
}

//+------------------------------------------------------------------+
//| Fresh entry POI confirmed on the just closed bar                 |
//+------------------------------------------------------------------+
bool LR_FindEntryPOI(const LRRange &r, const MqlRates &data[],
                     double &poiHigh, double &poiLow, datetime &poiTime)
{
   int n = ArraySize(data);
   int maxW = MathMin(g_cfg.maxGap + 2, n - 1);

   for(int w = 2; w <= maxW; w++)
   {
      if(!LR_HasWick(w, g_cfg.minWickRatio, 0.0, data))
         continue;

      double ph = 0.0, pl = 0.0;
      int ci = LR_FindConfirmation(w, g_cfg.maxGap, r.isBuy, ph, pl, data);
      if(ci != 1)
         continue;

      if(r.grabTime > 0 && data[w].time <= r.grabTime)
         continue;

      poiHigh = ph;
      poiLow  = pl;
      poiTime = data[w].time;
      return true;
   }
   return false;
}

//+------------------------------------------------------------------+
//| Fresh POI on the just closed bar, direction independent of any    |
//| range (used by the exit rule)                                    |
//+------------------------------------------------------------------+
bool LR_FindFreshPOI(const MqlRates &data[], const bool isBuy,
                     double &poiHigh, double &poiLow, datetime &poiTime)
{
   int n = ArraySize(data);
   int maxW = MathMin(g_cfg.maxGap + 2, n - 1);

   for(int w = 2; w <= maxW; w++)
   {
      if(!LR_HasWick(w, g_cfg.minWickRatio, 0.0, data))
         continue;

      double ph = 0.0, pl = 0.0;
      int ci = LR_FindConfirmation(w, g_cfg.maxGap, isBuy, ph, pl, data);
      if(ci != 1)
         continue;

      poiHigh = ph;
      poiLow  = pl;
      poiTime = data[w].time;
      return true;
   }
   return false;
}

//+------------------------------------------------------------------+
//| Higher timeframe bias                                            |
//|   Grouped strictly by direction. The lowest timeframe in the HTF  |
//|   list that has an ARMED range in that direction is the          |
//|   governing range; its band then decides. A higher timeframe      |
//|   never takes over when the chosen one's band excludes the price. |
//|   With an empty HTF list the filter is disabled.                 |
//+------------------------------------------------------------------+
bool LR_HTFBias(const string symbol, const bool isBuy, const double price,
                string &biasTf, double &bandLo, double &bandHi)
{
   biasTf = "";
   bandLo = 0.0;
   bandHi = 0.0;

   if(g_htfCount == 0)
      return true;

   for(int h = 0; h < g_htfCount; h++)
   {
      int best = -1;

      for(int i = 0; i < g_rangeCount; i++)
      {
         if(g_ranges[i].symbol != symbol || g_ranges[i].tfStr != g_htfs[h])
            continue;
         if(g_ranges[i].isBuy != isBuy)          // strictly this direction
            continue;
         if(!g_ranges[i].grabbed || g_ranges[i].retired)
            continue;
         if(best < 0 || g_ranges[i].grabTime > g_ranges[best].grabTime)
            best = i;
      }

      if(best < 0)
         continue;                               // this TF has no armed range here

      // the lowest armed timeframe is the governing range
      biasTf = g_htfs[h];
      double a = LR_PriceAt(g_ranges[best].lv, g_cfg.biasFromPct);
      double b = LR_PriceAt(g_ranges[best].lv, g_cfg.biasToPct);
      bandLo = (a < b ? a : b);
      bandHi = (a > b ? a : b);

      return (price >= bandLo && price <= bandHi);
   }
   return false;
}

//+------------------------------------------------------------------+
//| Supersede older bias within one timeframe: once a newer range in  |
//| the same direction arms, it replaces every older armed bias range |
//| of that symbol/timeframe/direction.                               |
//+------------------------------------------------------------------+
void LR_SupersedeBiasRanges(const string symbol, const string tfStr)
{
   if(!LR_IsBiasOnlyTf(tfStr))
      return;

   for(int d = 0; d < 2; d++)
   {
      bool isBuy = (d == LR_DIR_BUY);
      int newest = -1;

      for(int i = 0; i < g_rangeCount; i++)
      {
         if(g_ranges[i].symbol != symbol || g_ranges[i].tfStr != tfStr)
            continue;
         if(g_ranges[i].isBuy != isBuy)
            continue;
         if(!g_ranges[i].grabbed || g_ranges[i].retired)
            continue;
         if(newest < 0 || g_ranges[i].grabTime > g_ranges[newest].grabTime)
            newest = i;
      }

      if(newest < 0)
         continue;

      for(int i = 0; i < g_rangeCount; i++)
      {
         if(i == newest)
            continue;
         if(g_ranges[i].symbol != symbol || g_ranges[i].tfStr != tfStr)
            continue;
         if(g_ranges[i].isBuy != isBuy)
            continue;
         if(!g_ranges[i].grabbed || g_ranges[i].retired)
            continue;

         g_ranges[i].retired       = true;
         g_ranges[i].violated      = true;      // ends the drawn box here
         g_ranges[i].violationTime = TimeCurrent();
         LR_MetaStore(g_ranges[i]);

         LR_Log(StringFormat("%s %s %s: bias range superseded by a newer one",
                             symbol, tfStr, isBuy ? "BUY" : "SELL"));
      }
   }
}

//+------------------------------------------------------------------+
//| Entry pipeline for one symbol/timeframe                          |
//+------------------------------------------------------------------+
bool LR_TryEntry(const string symbol, const string tfStr, const MqlRates &data[])
{
   if(!g_cfg.tradeEnabled)
      return false;

   bool lockWhole = (AccountInfoInteger(ACCOUNT_MARGIN_MODE) != ACCOUNT_MARGIN_MODE_RETAIL_HEDGING);

   //--- every armed range with an open window and attempts left is a candidate,
   //--- evaluated newest-first. Only one order is placed per bar.
   int cand[];
   int nc = 0;
   for(int k = 0; k < g_rangeCount; k++)
   {
      if(g_ranges[k].symbol != symbol || g_ranges[k].tfStr != tfStr)
         continue;
      if(!g_ranges[k].grabbed || g_ranges[k].retired || g_ranges[k].won)
         continue;
      if(g_ranges[k].attempts >= g_cfg.maxAttempts)
         continue;

      // check the lock BEFORE the window: a range with a live position is
      // paused, so its windowEnd is deliberately in the past
      if(LR_PositionExists(symbol, g_ranges[k].isBuy, lockWhole))
         continue;

      if(g_ranges[k].windowEnd > 0 && TimeCurrent() >= g_ranges[k].windowEnd)
      {
         if(!LR_RangeHasOpenTrade(g_ranges[k].key))
         {
            g_ranges[k].retired = true;
            if(g_cfg.verbose)
               LR_Log(StringFormat("%s %s %s: range retired, window closed",
                                   symbol, tfStr,
                                   g_ranges[k].isBuy ? "BUY" : "SELL"));
         }
         continue;
      }

      ArrayResize(cand, nc + 1);
      cand[nc] = k;
      nc++;
   }

   if(nc == 0)
   {
      if(g_cfg.verbose)
         LR_Log(StringFormat("%s %s: no tradeable range on this bar", symbol, tfStr));
      return false;
   }

   for(int i = 0; i < nc - 1; i++)
   {
      for(int j = i + 1; j < nc; j++)
      {
         if(g_ranges[cand[j]].grabTime > g_ranges[cand[i]].grabTime)
         {
            int t = cand[i];
            cand[i] = cand[j];
            cand[j] = t;
         }
      }
   }

   string reason = "";
   int    dg = (int)SymbolInfoInteger(symbol, SYMBOL_DIGITS);

   for(int c = 0; c < nc; c++)
   {
      int ri = cand[c];
      LRRange r = g_ranges[ri];

      double ph = 0.0, pl = 0.0;
      datetime poiTime = 0;
      if(!LR_FindEntryPOI(r, data, ph, pl, poiTime))
      {
         reason = "no fresh entry POI";
         continue;
      }

      bool   isBuy = r.isBuy;
      double entry = isBuy ? SymbolInfoDouble(symbol, SYMBOL_ASK)
                           : SymbolInfoDouble(symbol, SYMBOL_BID);
      if(entry <= 0.0)
      {
         reason = "no market price";
         continue;
      }

      if(g_cfg.verbose)
         LR_Log(StringFormat("%s %s %s candidate: entry=%s band=[%s .. %s] "
                             "POI low/high=%s/%s grab=%s",
                             symbol, tfStr, isBuy ? "BUY" : "SELL",
                             DoubleToString(entry, dg),
                             DoubleToString(r.lv.neg25, dg),
                             DoubleToString(r.lv.lvl50, dg),
                             DoubleToString(pl, dg), DoubleToString(ph, dg),
                             TimeToString(r.grabTime, TIME_DATE|TIME_MINUTES)));

      // higher timeframe bias: the lowest armed HTF range in this direction
      // is the governing range; its band decides. See LR_HTFBias().
      string biasTf = "";
      double bandLo = 0.0, bandHi = 0.0;
      if(!LR_HTFBias(symbol, isBuy, entry, biasTf, bandLo, bandHi))
      {
         int bd = (int)SymbolInfoInteger(symbol, SYMBOL_DIGITS);
         if(biasTf == "")
            reason = "no armed HTF range in this direction";
         else
            reason = StringFormat("%s band [%s .. %s] excludes the price",
                                  biasTf, DoubleToString(bandLo, bd),
                                  DoubleToString(bandHi, bd));
         if(g_cfg.verbose)
            LR_Log("   rejected: " + reason);
         continue;
      }
      if(g_cfg.verbose)
         LR_Log("   HTF bias granted by " + biasTf);

      // entry band: -25% .. 50% (price terms, mirrored for sells)
      bool outside = isBuy ? (entry < r.lv.neg25 || entry >= r.lv.lvl50)
                           : (entry > r.lv.neg25 || entry <= r.lv.lvl50);
      if(outside)
      {
         reason = "entry outside the band";
         continue;
      }

      // stop beyond the entry POI.
      // A sell stop triggers on Ask while the POI high is a Bid level, so the
      // spread must be added there to keep the trigger aligned with the chart.
      // A buy stop already triggers on Bid, where the POI low lives, and the
      // entry at Ask already carries one spread of risk.
      double point  = SymbolInfoDouble(symbol, SYMBOL_POINT);
      double buffer = g_cfg.slBufferPoints * point;
      double spread = LR_SpreadPrice(symbol);
      double pad    = buffer + (isBuy ? 0.0 : spread);
      double sl     = isBuy ? (pl - pad) : (ph + pad);
      sl = LR_ApplyStopLevel(symbol, isBuy, entry, sl);

      double risk = isBuy ? (entry - sl) : (sl - entry);
      if(risk <= 0.0)
      {
         reason = "invalid stop distance";
         continue;
      }

      // RR is measured to the configured reference level (default 75%),
      // not to a take profit: the trade is trailed, not targeted.
      double rrLevel = LR_NormalizePrice(symbol, LR_PriceAt(r.lv, g_cfg.rrLevelPct));
      double reward  = isBuy ? (rrLevel - entry) : (entry - rrLevel);
      if(reward <= 0.0)
      {
         reason = "RR reference level is behind the entry";
         continue;
      }
      if(reward / risk < g_cfg.minRR)
      {
         reason = StringFormat("RR %.2f < %.2f", reward / risk, g_cfg.minRR);
         continue;
      }

      // sizing
      double basis = g_cfg.riskBasisBalance ? AccountInfoDouble(ACCOUNT_BALANCE)
                                            : AccountInfoDouble(ACCOUNT_EQUITY);
      if(basis <= 0.0)
      {
         reason = "no account basis";
         continue;
      }

      double riskMoney = basis * g_cfg.riskPct / 100.0;
      double maxMoney  = basis * g_cfg.maxRiskPct / 100.0;

      double lots = LR_CalcLots(symbol, riskMoney, risk);
      if(lots <= 0.0)
      {
         reason = "sizing returned 0 (tick value/size missing?)";
         continue;
      }

      double realRisk = LR_MoneyRisk(symbol, lots, risk);
      if(realRisk > maxMoney)
      {
         reason = StringFormat("min lot risk %.2f > cap %.2f", realRisk, maxMoney);
         continue;
      }

      string comment = StringFormat("LR %s %s", tfStr, isBuy ? "B" : "S");
      ulong ticket = 0;
      if(!LR_OpenMarket(symbol, isBuy, lots, sl, 0.0, comment, ticket))
      {
         reason = StringFormat("order rejected (retcode %u)", g_trade.ResultRetcode());
         continue;
      }

      LRTrade t;
      t.ticket = ticket;
      t.key    = r.key;
      t.symbol = symbol;
      t.isBuy  = isBuy;
      t.entry  = PositionSelectByTicket(ticket) ? PositionGetDouble(POSITION_PRICE_OPEN) : entry;
      t.sl     = sl;
      t.tp     = 0.0;
      t.priceTrail   = LR_PriceAt(r.lv, g_cfg.beLevelPct);
      t.priceBE      = LR_PriceAt(r.lv, g_cfg.beLevelPct);
      t.priceTrigger = LR_PriceAt(r.lv, 100.0);
      t.lvlTp        = 0.0;
      t.opened = TimeCurrent();
      t.beDone = false;
      t.tp2Done = false;
      t.lvl0       = r.lv.lvl0;
      t.height     = r.lv.height;
      t.cleared100 = false;
      t.oppPOIs    = 0;
      t.oppLevel   = 0.0;
      t.clearTime  = 0;
      LR_TradeAdd(t);

      g_ranges[ri].attempts++;
      LR_MetaStore(g_ranges[ri]);
      LR_MetaSave();
      LR_TradesSave();

      LR_Log(StringFormat("%s %s %s entry=%s sl=%s lots=%.2f rr@%g%%=%.2f",
                          symbol, tfStr, isBuy ? "BUY" : "SELL",
                          DoubleToString(t.entry, dg), DoubleToString(sl, dg),
                          lots, g_cfg.rrLevelPct, reward / risk));

      if(g_cfg.alerts)
         SendNotification(StringFormat("%s %s %s @ %s  SL %s  (no TP, trailed)",
                          symbol, tfStr, isBuy ? "BUY" : "SELL",
                          DoubleToString(t.entry, dg),
                          DoubleToString(sl, dg)));
      return true;
   }   // end candidate loop

   if(g_cfg.verbose)
      LR_Log(StringFormat("%s %s: %d candidate(s), nothing entered (%s)",
                          symbol, tfStr, nc, reason));

   return false;
}

//+------------------------------------------------------------------+
//| Exit rule: after clearing 100%, two opposite POIs close the trade |
//+------------------------------------------------------------------+
void LR_CheckExitPOIs(const string symbol, const string tfStr, const MqlRates &data[])
{
   for(int i = g_tradeCount - 1; i >= 0; i--)
   {
      if(!g_trades[i].cleared100)
         continue;
      if(g_trades[i].symbol != symbol)
         continue;
      if(LR_TfFromKey(g_trades[i].key) != tfStr)
         continue;

      //--- the counted opposite POI is invalidated by a close beyond it
      if(g_trades[i].oppPOIs > 0 && g_trades[i].oppLevel > 0.0)
      {
         bool broken = g_trades[i].isBuy ? (data[1].close > g_trades[i].oppLevel)
                                         : (data[1].close < g_trades[i].oppLevel);
         if(broken)
         {
            int dg = (int)SymbolInfoInteger(symbol, SYMBOL_DIGITS);
            LR_Log(StringFormat("%s %s %s: close beyond the opposite POI at %s - count reset",
                                symbol, tfStr, g_trades[i].isBuy ? "BUY" : "SELL",
                                DoubleToString(g_trades[i].oppLevel, dg)));
            g_trades[i].oppPOIs  = 0;
            g_trades[i].oppLevel = 0.0;
            LR_TradesSave();
         }
      }

      double ph = 0.0, pl = 0.0;
      datetime poiTime = 0;
      if(!LR_FindFreshPOI(data, !g_trades[i].isBuy, ph, pl, poiTime))
         continue;
      if(data[1].time <= g_trades[i].clearTime)
         continue;

      g_trades[i].oppPOIs++;
      g_trades[i].oppLevel = g_trades[i].isBuy ? ph : pl;
      LR_TradesSave();

      LR_Log(StringFormat("%s %s %s: opposite POI %d of %d after clearing 100%%",
                          symbol, tfStr, g_trades[i].isBuy ? "BUY" : "SELL",
                          g_trades[i].oppPOIs, g_cfg.exitPOICount));

      if(g_trades[i].oppPOIs >= g_cfg.exitPOICount)
      {
         ulong ticket = g_trades[i].ticket;
         if(g_trade.PositionClose(ticket))
            LR_Log(StringFormat("%s %s: closed on the opposite-POI rule", symbol, tfStr));
         else
            LR_Log(StringFormat("%s %s: close failed (retcode %u)", symbol, tfStr,
                                g_trade.ResultRetcode()));
      }
   }
}

//+------------------------------------------------------------------+
//| Refresh one symbol/timeframe pair                                |
//+------------------------------------------------------------------+
void LR_RefreshPair(const int pairIdx)
{
   if(pairIdx < 0 || pairIdx >= g_pairCount)
      return;

   string symbol = g_pairs[pairIdx].symbol;
   ENUM_TIMEFRAMES tf = g_pairs[pairIdx].tf;
   string tfStr = g_pairs[pairIdx].tfStr;

   int bars = Bars(symbol, tf);
   int need = MathMin(g_cfg.backfillBars, bars);
   int guard = g_cfg.maxConf + g_cfg.maxGap + 20;
   if(need < guard)
      return;

   MqlRates data[];
   if(CopyRates(symbol, tf, 0, need, data) < need)
      return;
   ArraySetAsSeries(data, true);

   bool full = (g_pairs[pairIdx].lastProcessed == 0);
   int  lastIdx = 0;

   if(!full)
   {
      lastIdx = iBarShift(symbol, tf, g_pairs[pairIdx].lastProcessed, false);
      if(lastIdx <= 0)
         return;
   }

   double minRange = g_cfg.minRangePoints * SymbolInfoDouble(symbol, SYMBOL_POINT);

   //--- detect ranges. The backfill scans all history; the live pass scans
   //--- only the bars that have just become eligible.
   //
   //   LR_ValidatePOI needs `minConf` bars AFTER the confirmation, so a range
   //   becomes valid only once its confirmation is at least minConf bars old.
   //   At that moment the POI sits at index (minConf + gap) with gap <= maxGap+1,
   //   so the live window must reach minConf + maxGap + 1, not maxGap + 2.
   int detFrom;
   if(full)
      detFrom = need - 2;
   else
   {
      int base    = g_cfg.minConf + g_cfg.maxGap + 2;
      int catchUp = lastIdx + g_cfg.minConf + g_cfg.maxGap + 2;
      detFrom = (catchUp > base ? catchUp : base);
   }
   if(detFrom > need - 2)
      detFrom = need - 2;

   for(int i = detFrom; i >= 2; i--)
   {
      if(!LR_HasWick(i, g_cfg.minWickRatio, minRange, data))
         continue;

      for(int d = 0; d < 2; d++)
      {
         bool isBuy = (d == LR_DIR_BUY);
         double ph = 0.0, pl = 0.0;
         int ci = LR_FindConfirmation(i, g_cfg.maxGap, isBuy, ph, pl, data);
         if(ci < 0)
            continue;
         if(!LR_ValidatePOI(i, ci, g_cfg.minConf, isBuy, pl, ph, data))
            continue;

         double top = 0.0, bottom = 0.0;
         LR_CalcBorders(i, ci, g_cfg.maxConf, isBuy, ph, pl, top, bottom, data);
         if(top <= bottom)
            continue;

         string key = LR_MakeKey(symbol, tfStr, data[i].time, isBuy);
         if(LR_FindRange(key) >= 0)
            continue;

         LRRange r;
         r.key         = key;
         r.symbol      = symbol;
         r.tfStr       = tfStr;
         r.tf          = tf;
         r.isBuy       = isBuy;
         r.poiTime     = data[i].time;
         r.confirmTime = data[ci].time;
         r.poiHigh     = ph;
         r.poiLow      = pl;
         r.top         = top;
         r.bottom      = bottom;
         LR_BuildLevels(isBuy, top, bottom, r.lv);

         r.grabbed      = false;
         r.violated     = false;
         r.retired      = false;
         r.won          = false;
         r.grabTime     = 0;
         r.windowEnd    = 0;
         r.violationTime = 0;
         r.lastEval     = 0;
         r.formBars     = 0;
         r.attempts     = 0;
         r.failures     = 0;

         LR_ApplyMeta(r);
         LR_EvalRange(r, data);

         if(!r.retired)
         {
            LR_AddRange(r);
            if(!full && g_cfg.verbose)
               LR_Log(StringFormat("new range %s %s %s POI %s", symbol, tfStr,
                                   isBuy ? "BUY" : "SELL",
                                   TimeToString(r.poiTime, TIME_DATE|TIME_MINUTES)));
         }
         else
            LR_MetaStore(r);
      }
   }

   //--- advance tracked ranges of this pair
   for(int k = 0; k < g_rangeCount; k++)
   {
      if(g_ranges[k].symbol != symbol || g_ranges[k].tfStr != tfStr)
         continue;
      LR_EvalRange(g_ranges[k], data);
      LR_MetaStore(g_ranges[k]);
   }

   //--- drop retired ranges of this pair (their metadata is persisted)
   for(int k = g_rangeCount - 1; k >= 0; k--)
   {
      if(g_ranges[k].symbol != symbol || g_ranges[k].tfStr != tfStr)
         continue;

      // a range whose confirmation fell out of the data window can no longer
      // be evaluated; drop it instead of letting it accumulate. Ranges with an
      // open position are kept so the retry bookkeeping still works.
      if(!g_ranges[k].retired && g_ranges[k].confirmTime < data[need - 1].time)
      {
         if(!LR_RangeHasOpenTrade(g_ranges[k].key))
            g_ranges[k].retired = true;
      }

      if(!g_ranges[k].retired)
         continue;
      for(int m = k; m < g_rangeCount - 1; m++)
         g_ranges[m] = g_ranges[m + 1];
      g_rangeCount--;
      ArrayResize(g_ranges, g_rangeCount);
   }

   //--- a newer armed bias range replaces the older ones on its timeframe
   if(LR_IsBiasOnlyTf(tfStr))
      LR_SupersedeBiasRanges(symbol, tfStr);

   //--- live entries only (never from the initial backfill)
   if(!full)
   {
      if(g_pairs[pairIdx].tradeable)
         LR_TryEntry(symbol, tfStr, data);

      LR_CheckExitPOIs(symbol, tfStr, data);
      g_drawDirty = true;
   }

   g_pairs[pairIdx].lastProcessed = data[1].time;
}

//+------------------------------------------------------------------+
//| Trade management (break-even, protective stop)                   |
//+------------------------------------------------------------------+
void LR_HandleClosed(const int idx)
{
   ulong ticket = g_trades[idx].ticket;
   string key   = g_trades[idx].key;
   string sym   = g_trades[idx].symbol;
   bool   isBuy = g_trades[idx].isBuy;

   double profit = LR_PositionProfit(ticket);
   double outPx  = LR_PositionOutPrice(ticket);

   // a break-even exit is not a failure
   bool beExit = false;
   if(g_trades[idx].beDone && outPx > 0.0)
   {
      double point = SymbolInfoDouble(sym, SYMBOL_POINT);
      double tol   = LR_SpreadPrice(sym) + 3.0 * point;
      if(MathAbs(outPx - g_trades[idx].entry) <= tol)
         beExit = true;
   }

   int ri = LR_FindRange(key);
   if(ri >= 0)
   {
      // the range stopped ageing while this position was open: give the time
      // back so the same number of bars remains for a retry
      long openSeconds = (long)(TimeCurrent() - g_trades[idx].opened);
      if(openSeconds > 0 && g_ranges[ri].windowEnd > 0)
         g_ranges[ri].windowEnd += (datetime)openSeconds;

      if(beExit)
      {
         // attempt consumed, but not counted as a failure
      }
      else if(profit > 0.0)
      {
         g_ranges[ri].won     = true;
         g_ranges[ri].retired = true;
      }
      else
      {
         g_ranges[ri].failures++;
         if(g_ranges[ri].failures >= g_cfg.maxAttempts)
            g_ranges[ri].retired = true;

         LR_Log(StringFormat("%s: attempt %d failed (%d/%d), range %s",
                             g_trades[idx].symbol,
                             g_ranges[ri].attempts,
                             g_ranges[ri].failures, g_cfg.maxAttempts,
                             g_ranges[ri].retired ? "cancelled" : "still valid"));
      }
      LR_MetaStore(g_ranges[ri]);
   }

   LR_MetaSave();
   LR_TradeRemove(idx);
   LR_TradesSave();
   g_drawDirty = true;
}

void LR_ManageTrades()
{
   for(int i = g_tradeCount - 1; i >= 0; i--)
   {
      ulong ticket = g_trades[i].ticket;
      if(ticket == 0)
         continue;

      if(!PositionSelectByTicket(ticket))
      {
         LR_HandleClosed(i);
         continue;
      }

      if(g_trades[i].height <= 0.0)
         continue;   // levels unknown (reconciled position): leave untouched

      string symbol = g_trades[i].symbol;
      bool   isBuy  = g_trades[i].isBuy;
      double entry  = PositionGetDouble(POSITION_PRICE_OPEN);
      double sl     = PositionGetDouble(POSITION_SL);
      double tp     = PositionGetDouble(POSITION_TP);
      double px     = isBuy ? SymbolInfoDouble(symbol, SYMBOL_BID)
                            : SymbolInfoDouble(symbol, SYMBOL_ASK);
      if(px <= 0.0)
         continue;

      double point   = SymbolInfoDouble(symbol, SYMBOL_POINT);
      double spread  = LR_SpreadPrice(symbol);
      double minMove = 10.0 * point;

      //--- position of price on the range scale, in trade direction
      double pPct = (isBuy ? (px - g_trades[i].lvl0) : (g_trades[i].lvl0 - px))
                    / g_trades[i].height * 100.0;

      //--- clearing 100% arms the opposite-POI exit rule
      if(!g_trades[i].cleared100 && pPct >= 100.0)
      {
         g_trades[i].cleared100 = true;
         g_trades[i].clearTime  = TimeCurrent();
         LR_TradesSave();
      }

      //--- stepped trail
      //      p <  beLevel            : original stop
      //      p == beLevel            : break-even (needs beRR and the level)
      //      p == beLevel + k * step : stop at k * step % of the range
      if(pPct < g_cfg.beLevelPct)
         continue;

      double k = MathFloor((pPct - g_cfg.beLevelPct) / g_cfg.trailStepPct);
      if(k < 0.0)
         k = 0.0;

      double target = 0.0;
      if(k == 0.0)
      {
         if(g_trades[i].beDone)
            continue;

         double risk0 = isBuy ? (entry - g_trades[i].sl) : (g_trades[i].sl - entry);
         if(risk0 <= 0.0)
            continue;

         double rrTarget = risk0 * g_cfg.beRR;
         bool rrOk = isBuy ? ((px - entry) >= rrTarget) : ((entry - px) >= rrTarget);
         if(!rrOk)
            continue;

         target = isBuy ? entry + spread : entry - spread;
      }
      else
      {
         double lvl = LR_TradeLevel(g_trades[i], k * g_cfg.trailStepPct);
         target = isBuy ? lvl + spread : lvl - spread;
      }

      target = LR_NormalizePrice(symbol, target);

      bool better = isBuy ? (target > sl) : (target < sl || sl <= 0.0);
      if(!better)
         continue;

      long   stopsLevel = SymbolInfoInteger(symbol, SYMBOL_TRADE_STOPS_LEVEL);
      double minDist    = (double)stopsLevel * point;
      if(MathAbs(px - target) < MathMax(minMove, minDist))
         continue;

      if(!LR_ModifyStops(ticket, target, tp))
         continue;

      if(k == 0.0)
         g_trades[i].beDone = true;
      LR_TradesSave();

      int dg = (int)SymbolInfoInteger(symbol, SYMBOL_DIGITS);
      LR_Log(StringFormat("%s %s %s stop -> %s (%g%% of range)",
                          symbol, LR_TfFromKey(g_trades[i].key),
                          isBuy ? "BUY" : "SELL",
                          DoubleToString(target, dg),
                          k * g_cfg.trailStepPct));
   }
}

//+------------------------------------------------------------------+
//| Drawing (chart symbol only)                                      |
//|   same filtering and visual hierarchy as the indicator:          |
//|     chart timeframe -> full colours                              |
//|     higher          -> pale colours                              |
//|     lower           -> neutral grey                              |
//+------------------------------------------------------------------+
void LR_DrawRanges()
{
   string prefix = "LREA_" + _Symbol + "_";

   ObjectsDeleteAll(0, prefix);

   if(!g_cfg.draw)
   {
      ChartRedraw();
      return;
   }

   int chartSec = PeriodSeconds(_Period);
   long cutoff = 0;
   if(g_cfg.drawHistoryBars > 0)
      cutoff = (long)TimeCurrent() - (long)g_cfg.drawHistoryBars * chartSec;

   LRRange buys[], sells[];
   int nb = 0, ns = 0;
   int drawn = 0;

   for(int i = 0; i < g_rangeCount; i++)
   {
      if(g_ranges[i].symbol != _Symbol)
         continue;
      if(g_ranges[i].retired)
         continue;
      if(!g_cfg.showPending && !g_ranges[i].grabbed)
         continue;
      if(cutoff > 0 && (long)g_ranges[i].poiTime < cutoff)
         continue;

      if(g_ranges[i].isBuy)
      {
         ArrayResize(buys, nb + 1);
         buys[nb] = g_ranges[i];
         nb++;
      }
      else
      {
         ArrayResize(sells, ns + 1);
         sells[ns] = g_ranges[i];
         ns++;
      }
   }

   if(g_cfg.filterOverlaps)
   {
      LR_FilterOverlaps(buys, nb, true, g_cfg.overlapCandles);
      LR_FilterOverlaps(sells, ns, false, g_cfg.overlapCandles);
   }

   LRDrawStyle st;
   st.prefix    = prefix;
   st.chartTF   = _Period;
   st.buy       = g_cfg.buyColor;
   st.sell      = g_cfg.sellColor;
   st.paleBuy   = g_cfg.paleBuyColor;
   st.paleSell  = g_cfg.paleSellColor;
   st.ltf       = g_cfg.ltfColor;
   st.labels    = true;

   for(int i = 0; i < nb; i++)
      if(LR_DrawOne(buys[i], i, "Buy", st))
         drawn++;
   for(int i = 0; i < ns; i++)
      if(LR_DrawOne(sells[i], i, "Sell", st))
         drawn++;

   if(g_cfg.verbose || drawn == 0)
      LR_Log(StringFormat("draw %s %s: %d ranges for this symbol (%d buy, %d sell), %d objects created",
                          _Symbol, GetPeriodCode(_Period), nb + ns, nb, ns, drawn));

   ChartRedraw();
}

//+------------------------------------------------------------------+
//| UI panel                                                         |
//+------------------------------------------------------------------+
void LR_SyncPanel()
{
   if(!g_panelReady)
      return;
   g_cfg.tradeEnabled = g_panel.GetState(g_btnTrade);
   g_cfg.draw         = g_panel.GetState(g_btnDraw);
   g_cfg.alerts       = g_panel.GetState(g_btnAlerts);
}

bool LR_PanelInit()
{
   if(!g_panel.Create("LREA_CTRL", 10, 20, UI_PANEL_WIDTH, "LIQUIDITY RANGE EA", false))
   {
      LR_Log("panel creation failed");
      return false;
   }

   g_btnTrade  = g_panel.AddToggle("trade",  "Trading",      g_cfg.tradeEnabled);
   g_btnDraw   = g_panel.AddToggle("draw",   "Draw Ranges",  g_cfg.draw);
   g_btnAlerts = g_panel.AddToggle("alerts", "Send Alerts",  g_cfg.alerts);

   if(!LR_IsTester())
   {
      g_panel.EnablePersistence("LiquidityRangeEA");
      g_panel.LoadStates();
   }
   g_panelReady = true;
   LR_SyncPanel();
   ChartRedraw();
   return true;
}

//+------------------------------------------------------------------+
//| Per-tick engine step                                             |
//+------------------------------------------------------------------+
void LR_EngineTick()
{
   for(int i = 0; i < g_pairCount; i++)
   {
      datetime barOpen = iTime(g_pairs[i].symbol, g_pairs[i].tf, 0);
      if(barOpen == 0)
         continue;
      if(barOpen == g_pairs[i].lastBarOpen)
         continue;

      g_pairs[i].lastBarOpen = barOpen;
      LR_RefreshPair(i);
   }

   LR_ReconcilePositions();
   LR_ManageTrades();

   if(g_drawDirty)
   {
      g_drawDirty = false;
      LR_DrawRanges();
   }
}

//+------------------------------------------------------------------+
//| Initialisation                                                   |
//+------------------------------------------------------------------+
bool LR_EngineInit(const LRSettings &cfg, const string symbolsStr,
                   const string tfsStr, const string htfStr)
{
   g_cfg     = cfg;
   g_lrMagic = cfg.magic;
   g_trade.SetExpertMagicNumber(cfg.magic);

   LR_SplitCSV(symbolsStr, g_symbols);
   g_symbolCount = ArraySize(g_symbols);
   if(g_symbolCount == 0)
   {
      LR_Log("no symbols configured");
      return false;
   }

   //--- timeframes, de-duplicated and sorted ascending by duration
   string raw[];
   LR_SplitCSV(tfsStr, raw);
   ArrayResize(g_tfs, 0);
   int rawCount = ArraySize(raw);
   for(int i = 0; i < rawCount; i++)
   {
      ENUM_TIMEFRAMES tf = GetPeriodValue(raw[i]);
      if(tf == PERIOD_CURRENT)
      {
         LR_Log("unknown timeframe: " + raw[i]);
         continue;
      }

      bool dup = false;
      for(int j = 0; j < g_tfCount; j++)
         if(g_tfs[j] == raw[i])
            dup = true;
      if(dup)
         continue;

      ArrayResize(g_tfs, g_tfCount + 1);
      g_tfs[g_tfCount] = raw[i];
      g_tfCount++;
   }

   if(g_tfCount == 0)
   {
      LR_Log("no valid timeframes configured");
      return false;
   }

   for(int i = 1; i < g_tfCount; i++)
   {
      string cur = g_tfs[i];
      int j = i - 1;
      while(j >= 0 && PeriodSeconds(GetPeriodValue(g_tfs[j])) > PeriodSeconds(GetPeriodValue(cur)))
      {
         g_tfs[j + 1] = g_tfs[j];
         j--;
      }
      g_tfs[j + 1] = cur;
   }

   //--- higher timeframes used only for the directional bias
   string rawHtf[];
   LR_SplitCSV(htfStr, rawHtf);
   ArrayResize(g_htfs, 0);
   g_htfCount = 0;
   int rawHtfCount = ArraySize(rawHtf);
   for(int i = 0; i < rawHtfCount; i++)
   {
      ENUM_TIMEFRAMES tf = GetPeriodValue(rawHtf[i]);
      if(tf == PERIOD_CURRENT)
      {
         LR_Log("unknown HTF timeframe: " + rawHtf[i]);
         continue;
      }

      bool dup = false;
      for(int j = 0; j < g_htfCount; j++)
         if(g_htfs[j] == rawHtf[i])
            dup = true;
      if(dup)
         continue;

      ArrayResize(g_htfs, g_htfCount + 1);
      g_htfs[g_htfCount] = rawHtf[i];
      g_htfCount++;
   }

   //--- ascending: the lowest HTF is consulted first
   for(int i = 1; i < g_htfCount; i++)
   {
      string cur = g_htfs[i];
      int j = i - 1;
      while(j >= 0 && PeriodSeconds(GetPeriodValue(g_htfs[j])) > PeriodSeconds(GetPeriodValue(cur)))
      {
         g_htfs[j + 1] = g_htfs[j];
         j--;
      }
      g_htfs[j + 1] = cur;
   }

   //--- pairs
   g_pairCount = 0;
   ArrayResize(g_pairs, 0);
   for(int s = 0; s < g_symbolCount; s++)
   {
      if(!SymbolSelect(g_symbols[s], true))
      {
         LR_Log("cannot select symbol: " + g_symbols[s]);
         continue;
      }
      for(int t = 0; t < g_tfCount; t++)
         LR_AddPair(g_symbols[s], g_tfs[t], GetPeriodValue(g_tfs[t]), true);

      //--- HTF pairs: tracked for the bias, never traded
      for(int t = 0; t < g_htfCount; t++)
         LR_AddPair(g_symbols[s], g_htfs[t], GetPeriodValue(g_htfs[t]), false);
   }

   //--- the chart's own symbol/timeframe is always tracked for display, so the
   //--- chart shows ranges even when it is not part of the traded list
   string chartTfStr = GetPeriodCode(_Period);
   if(LR_FindPair(_Symbol, chartTfStr) < 0)
   {
      LR_AddPair(_Symbol, chartTfStr, _Period, false);
      LR_Log(StringFormat("chart %s %s is not in the traded list - ranges shown, "
                          "no trades on this chart. Add it to InpSymbols to trade it.",
                          _Symbol, chartTfStr));
   }
   if(g_pairCount == 0)
   {
      LR_Log("no valid symbols/timeframes");
      return false;
   }

   LR_MetaLoad();
   LR_TradesLoad();

   //--- data availability: a pair with too few bars is skipped silently at run time
   int guard = g_cfg.maxConf + g_cfg.maxGap + 20;
   for(int i = 0; i < g_pairCount; i++)
   {
      int bars = Bars(g_pairs[i].symbol, g_pairs[i].tf);
      if(bars < guard)
         LR_Log(StringFormat("WARNING: %s %s has only %d bars (need %d) - pair skipped. "
                             "Check that the broker offers this timeframe.",
                             g_pairs[i].symbol, g_pairs[i].tfStr, bars, guard));
   }

   //--- one-time backfill of ranges (no entries here)
   for(int i = 0; i < g_pairCount; i++)
   {
      g_pairs[i].lastBarOpen = iTime(g_pairs[i].symbol, g_pairs[i].tf, 0);
      LR_RefreshPair(i);
   }

   LR_ReconcilePositions();

   int armed = 0;
   for(int i = 0; i < g_rangeCount; i++)
      if(g_ranges[i].grabbed && !g_ranges[i].retired)
         armed++;

   LR_Log(StringFormat("initialised: %d symbols x %d timeframes, %d ranges tracked (%d armed)",
                       g_symbolCount, g_tfCount, g_rangeCount, armed));

   string htfList = "";
   for(int i = 0; i < g_htfCount; i++)
      htfList += (i > 0 ? "," : "") + g_htfs[i];
   LR_Log(htfList == "" ? "HTF bias: disabled"
                        : StringFormat("HTF bias: %s (%g%%..%g%% of an armed HTF range)",
                                       htfList, g_cfg.biasFromPct, g_cfg.biasToPct));

   int maxEntrySec = 0;
   for(int i = 0; i < g_tfCount; i++)
   {
      int sec = PeriodSeconds(GetPeriodValue(g_tfs[i]));
      if(sec > maxEntrySec)
         maxEntrySec = sec;
   }
   for(int i = 0; i < g_htfCount; i++)
   {
      if(PeriodSeconds(GetPeriodValue(g_htfs[i])) <= maxEntrySec)
         LR_Log("WARNING: HTF " + g_htfs[i] + " is not higher than every entry timeframe");
      if(LR_IsEntryTf(g_htfs[i]))
         LR_Log("WARNING: " + g_htfs[i] + " is both an entry and an HTF timeframe; "
                "it keeps the entry expiry, so the bias from it is time-limited");
   }

   if(armed == 0)
      LR_Log("WARNING: no armed ranges after the backfill - no trade is possible "
             "until a range grabs liquidity");

   if(g_cfg.verbose)
   {
      for(int p = 0; p < g_pairCount; p++)
      {
         int total = 0, live = 0;
         for(int i = 0; i < g_rangeCount; i++)
         {
            if(g_ranges[i].symbol != g_pairs[p].symbol || g_ranges[i].tfStr != g_pairs[p].tfStr)
               continue;
            total++;
            if(g_ranges[i].grabbed && !g_ranges[i].retired)
               live++;
         }
         LR_Log(StringFormat("   %s %s: %d ranges, %d armed",
                             g_pairs[p].symbol, g_pairs[p].tfStr, total, live));
      }
   }

   g_drawDirty = true;
   return true;
}

//+------------------------------------------------------------------+
//| Adopt positions that exist before this EA run                    |
//+------------------------------------------------------------------+
bool LR_ReconcilePositions()
{
   bool added = false;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0 || !PositionSelectByTicket(ticket))
         continue;
      if(PositionGetInteger(POSITION_MAGIC) != g_cfg.magic)
         continue;
      if(LR_TradeFind(ticket) >= 0)
         continue;

      LRTrade t;
      t.ticket = ticket;
      t.key    = "";
      t.symbol = PositionGetString(POSITION_SYMBOL);
      t.isBuy  = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY);
      t.entry  = PositionGetDouble(POSITION_PRICE_OPEN);
      t.sl     = PositionGetDouble(POSITION_SL);
      t.tp     = PositionGetDouble(POSITION_TP);
      t.opened = (datetime)PositionGetInteger(POSITION_TIME);
      t.priceTrail   = 0.0;
      t.priceBE      = 0.0;
      t.priceTrigger = 0.0;
      t.lvlTp        = 0.0;
      t.beDone = false;
      t.tp2Done = false;
      t.lvl0 = 0.0;
      t.height = 0.0;
      t.cleared100 = false;
      t.oppPOIs = 0;
      t.oppLevel = 0.0;
      t.clearTime = 0;

      int best = -1;
      for(int k = 0; k < g_rangeCount; k++)
      {
         if(g_ranges[k].symbol != t.symbol || g_ranges[k].isBuy != t.isBuy)
            continue;
         if(g_ranges[k].grabTime > t.opened)
            continue;
         if(best < 0 || g_ranges[k].grabTime > g_ranges[best].grabTime)
            best = k;
      }
      if(best >= 0)
      {
         t.key          = g_ranges[best].key;
         t.priceBE      = LR_PriceAt(g_ranges[best].lv, g_cfg.beLevelPct);
         t.priceTrail   = t.priceBE;
         t.priceTrigger = LR_PriceAt(g_ranges[best].lv, 100.0);
         t.lvlTp        = 0.0;
         t.lvl0         = g_ranges[best].lv.lvl0;
         t.height       = g_ranges[best].lv.height;
      }
      else
         LR_Log(StringFormat("adopted position %I64u on %s with no matching range - "
                             "stop management disabled for it", ticket, t.symbol));
      LR_TradeAdd(t);
      added = true;
   }
   if(added)
      LR_TradesSave();
   return added;
}

//+------------------------------------------------------------------+
//| Shutdown                                                         |
//+------------------------------------------------------------------+
void LR_EngineDeinit()
{
   LR_MetaSave();
   LR_TradesSave();

   if(g_panelReady)
   {
      if(!LR_IsTester())
         g_panel.SaveStates();
      g_panel.Destroy();
      g_panelReady = false;
   }
   ObjectsDeleteAll(0, "LREA_" + _Symbol + "_");
   ChartRedraw();
}

#endif // LR_ENGINE_MQH
