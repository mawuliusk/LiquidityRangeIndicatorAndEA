//+------------------------------------------------------------------+
//| LRCommon.mqh                                                     |
//| Shared types, configuration and helpers for the LiquidityRange   |
//| indicator and Expert Advisor.                                     |
//+------------------------------------------------------------------+
#ifndef LR_COMMON_MQH
#define LR_COMMON_MQH

//--- direction of a range / trade
enum ENUM_LR_DIR
{
   LR_DIR_BUY  = 0,
   LR_DIR_SELL = 1
};

//+------------------------------------------------------------------+
//| Percentage level system of a range, in the direction of trade    |
//|   0%   = POI extreme (bottom for buy, top for sell)              |
//|   100% = far border (top for buy, bottom for sell)               |
//+------------------------------------------------------------------+
struct LRLevels
{
   bool     valid;
   bool     isBuy;
   double   height;
   double   neg25;      // -25% : outside the range, entry-band floor
   double   lvl0;       //   0% : POI extreme
   double   lvl25;      //  25% : protective stop after 100%
   double   lvl50;      //  50% : entry-band ceiling
   double   lvl75;      //  75% : break-even trigger
   double   lvl100;     // 100% : far border
   double   lvl125;     // 125% : beyond the range
};

void LR_BuildLevels(const bool isBuy, const double top, const double bottom, LRLevels &lv)
{
   lv.valid = false;
   lv.isBuy = isBuy;
   lv.height = 0.0;

   double h = top - bottom;
   if(h <= 0.0)
      return;

   lv.height = h;
   lv.valid  = true;

   if(isBuy)
   {
      lv.lvl0   = bottom;
      lv.lvl100 = top;
      lv.neg25  = bottom - 0.25 * h;
      lv.lvl25  = bottom + 0.25 * h;
      lv.lvl50  = bottom + 0.50 * h;
      lv.lvl75  = bottom + 0.75 * h;
      lv.lvl125 = top    + 0.25 * h;
   }
   else
   {
      lv.lvl0   = top;
      lv.lvl100 = bottom;
      lv.neg25  = top    + 0.25 * h;
      lv.lvl25  = top    - 0.25 * h;
      lv.lvl50  = top    - 0.50 * h;
      lv.lvl75  = top    - 0.75 * h;
      lv.lvl125 = bottom - 0.25 * h;
   }
}

double LR_PriceAt(const LRLevels &lv, const double pct)
{
   if(!lv.valid)
      return 0.0;
   return lv.isBuy ? lv.lvl0 + pct * lv.height / 100.0
                   : lv.lvl0 - pct * lv.height / 100.0;
}

//+------------------------------------------------------------------+
//| A detected liquidity range                                       |
//+------------------------------------------------------------------+
struct LRRange
{
   string          key;
   string          symbol;
   string          tfStr;
   ENUM_TIMEFRAMES tf;
   bool            isBuy;

   datetime        poiTime;          // range POI bar
   datetime        confirmTime;      // confirmation candle
   datetime        grabTime;         // liquidity grab (0 = not grabbed)
   datetime        windowEnd;        // grab + formBars candles
   datetime        violationTime;    // close beyond the far border
   datetime        lastEval;         // newest bar already evaluated

   double          poiHigh;
   double          poiLow;
   double          top;
   double          bottom;
   LRLevels        lv;

   int             formBars;         // grab bar - POI bar
   bool            grabbed;
   bool            violated;
   bool            retired;
   bool            won;
   int             attempts;
   int             failures;
};

//+------------------------------------------------------------------+
//| An open position tracked by the EA                               |
//+------------------------------------------------------------------+
struct LRTrade
{
   ulong    ticket;
   string   key;
   string   symbol;
   bool     isBuy;
   double   entry;
   double   sl;
   double   tp;
   double   priceTrail;      // legacy: PriceAt(beLevelPct)
   double   priceBE;         // legacy: PriceAt(beLevelPct)
   double   priceTrigger;    // legacy: PriceAt(100)
   double   lvlTp;           // legacy: unused (no fixed TP)
   datetime opened;
   bool     beDone;
   bool     tp2Done;         // legacy
   //--- range scale, used to compute any level at run time
   double   lvl0;
   double   height;
   //--- exit rule: opposite POIs after the 100% level is cleared
   bool     cleared100;
   int      oppPOIs;
   double   oppLevel;        // close beyond this resets the count
   datetime clearTime;
};

//+------------------------------------------------------------------+
//| Runtime settings handed from the shell to the engine             |
//+------------------------------------------------------------------+
struct LRSettings
{
   int    backfillBars;
   double minWickRatio;
   double minRangePoints;
   int    maxGap;
   int    minConf;
   int    maxConf;
   double rrLevelPct;
   double minRR;
   double slBufferPoints;
   double riskPct;
   double maxRiskPct;
   bool   riskBasisBalance;
   long   magic;
   int    maxAttempts;
   double beRR;
   double beLevelPct;
   double trailStepPct;
   int    exitPOICount;
   double biasFromPct;
   double biasToPct;
   bool   verbose;
   bool   tradeEnabled;
   bool   draw;
   bool   alerts;
   //--- drawing
   color  buyColor;
   color  sellColor;
   color  paleBuyColor;
   color  paleSellColor;
   color  ltfColor;
   bool   showPending;
   bool   filterOverlaps;
   int    overlapCandles;
   int    drawHistoryBars;
};

//+------------------------------------------------------------------+
//| Timeframe helpers                                                |
//+------------------------------------------------------------------+
string GetPeriodCode(const int period)
{
   switch(period)
   {
      case PERIOD_M1:  return "M1";
      case PERIOD_M2:  return "M2";
      case PERIOD_M3:  return "M3";
      case PERIOD_M4:  return "M4";
      case PERIOD_M5:  return "M5";
      case PERIOD_M6:  return "M6";
      case PERIOD_M10: return "M10";
      case PERIOD_M12: return "M12";
      case PERIOD_M15: return "M15";
      case PERIOD_M20: return "M20";
      case PERIOD_M30: return "M30";
      case PERIOD_H1:  return "H1";
      case PERIOD_H2:  return "H2";
      case PERIOD_H3:  return "H3";
      case PERIOD_H4:  return "H4";
      case PERIOD_H6:  return "H6";
      case PERIOD_H8:  return "H8";
      case PERIOD_H12: return "H12";
      case PERIOD_D1:  return "D1";
      case PERIOD_W1:  return "W1";
      case PERIOD_MN1: return "MN1";
   }
   return "M1";
}

ENUM_TIMEFRAMES GetPeriodValue(const string code)
{
   if(code == "M1")  return PERIOD_M1;
   if(code == "M2")  return PERIOD_M2;
   if(code == "M3")  return PERIOD_M3;
   if(code == "M4")  return PERIOD_M4;
   if(code == "M5")  return PERIOD_M5;
   if(code == "M6")  return PERIOD_M6;
   if(code == "M10") return PERIOD_M10;
   if(code == "M12") return PERIOD_M12;
   if(code == "M15") return PERIOD_M15;
   if(code == "M20") return PERIOD_M20;
   if(code == "M30") return PERIOD_M30;
   if(code == "H1")  return PERIOD_H1;
   if(code == "H2")  return PERIOD_H2;
   if(code == "H3")  return PERIOD_H3;
   if(code == "H4")  return PERIOD_H4;
   if(code == "H6")  return PERIOD_H6;
   if(code == "H8")  return PERIOD_H8;
   if(code == "H12") return PERIOD_H12;
   if(code == "D1")  return PERIOD_D1;
   if(code == "W1")  return PERIOD_W1;
   if(code == "MN1") return PERIOD_MN1;
   return PERIOD_CURRENT;
}

//+------------------------------------------------------------------+
//| Split a comma separated list, trimming blanks                    |
//+------------------------------------------------------------------+
int LR_SplitCSV(const string src, string &out[])
{
   ArrayResize(out, 0);

   string parts[];
   int n = StringSplit(src, ',', parts);
   int count = 0;
   for(int i = 0; i < n; i++)
   {
      string s = parts[i];
      StringTrimLeft(s);
      StringTrimRight(s);
      if(s == "")
         continue;
      ArrayResize(out, count + 1);
      out[count] = s;
      count++;
   }
   return count;
}

//+------------------------------------------------------------------+
//| Unique key of a range (survives restarts)                        |
//+------------------------------------------------------------------+
string LR_MakeKey(const string symbol, const string tfStr, const datetime poiTime, const bool isBuy)
{
   return StringFormat("%s|%s|%I64d|%s", symbol, tfStr, (long)poiTime, isBuy ? "B" : "S");
}

//+------------------------------------------------------------------+
//| Price helpers                                                    |
//+------------------------------------------------------------------+
double LR_NormalizePrice(const string symbol, const double price)
{
   int digits = (int)SymbolInfoInteger(symbol, SYMBOL_DIGITS);
   return NormalizeDouble(price, digits);
}

double LR_SpreadPrice(const string symbol)
{
   double ask = SymbolInfoDouble(symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(symbol, SYMBOL_BID);
   double s = ask - bid;
   return (s > 0.0 ? s : 0.0);
}

void LR_Log(const string msg)
{
   Print("[LiquidityRange] ", msg);
}

//+------------------------------------------------------------------+
//| True when running inside the Strategy Tester                     |
//+------------------------------------------------------------------+
bool LR_IsTester()
{
   return (MQLInfoInteger(MQL_TESTER) > 0);
}

#endif // LR_COMMON_MQH
