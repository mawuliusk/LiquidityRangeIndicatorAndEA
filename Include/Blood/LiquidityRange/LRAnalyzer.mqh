//+------------------------------------------------------------------+
//| LRAnalyzer.mqh                                                   |
//| Pure range-detection functions over a series-ordered MqlRates    |
//| array (index 0 = newest bar). No chart objects, no trading.       |
//+------------------------------------------------------------------+
#ifndef LR_ANALYZER_MQH
#define LR_ANALYZER_MQH

#include "LRCommon.mqh"

//+------------------------------------------------------------------+
//| A candle carrying a wick of at least minWickRatio of its range   |
//+------------------------------------------------------------------+
bool LR_HasWick(const int shift, const double minWickRatio,
                const double minRange, const MqlRates &data[])
{
   int n = ArraySize(data);
   if(shift < 0 || shift >= n)
      return false;

   double o = data[shift].open;
   double c = data[shift].close;
   double h = data[shift].high;
   double l = data[shift].low;

   if(h == l)
      return false;

   double range = h - l;
   if(minRange > 0.0 && range < minRange)
      return false;

   double upperWick = h - MathMax(o, c);
   double lowerWick = MathMin(o, c) - l;

   return (upperWick >= minWickRatio * range) || (lowerWick >= minWickRatio * range);
}

//+------------------------------------------------------------------+
//| Confirmation of a POI: a candle that closes beyond the wick.     |
//| Returns the confirmation index, or -1. Also returns the POI      |
//| high/low extended across the candles between wick and confirm.   |
//+------------------------------------------------------------------+
int LR_FindConfirmation(const int wickIndex, const int maxGap, const bool isBuy,
                        double &poiHigh, double &poiLow, const MqlRates &data[])
{
   int n = ArraySize(data);
   if(wickIndex < 0 || wickIndex >= n)
      return -1;

   poiHigh = data[wickIndex].high;
   poiLow  = data[wickIndex].low;

   double wickLow  = poiLow;
   double wickHigh = poiHigh;

   for(int gap = 1; gap <= maxGap + 1; gap++)
   {
      int ci = wickIndex - gap;
      if(ci < 0)
         break;

      if(data[ci].high > poiHigh)
         poiHigh = data[ci].high;
      if(data[ci].low < poiLow)
         poiLow = data[ci].low;

      if(isBuy)
      {
         if(data[ci].close < wickLow)
            return -1;
         if(data[ci].close > wickHigh)
            return ci;
      }
      else
      {
         if(data[ci].close > wickHigh)
            return -1;
         if(data[ci].close < wickLow)
            return ci;
      }
   }
   return -1;
}

//+------------------------------------------------------------------+
//| Range borders: POI extremes extended across the candles between  |
//| the POI and the confirmation.                                    |
//+------------------------------------------------------------------+
void LR_CalcBorders(const int wickIndex, const int confirmIndex, const int maxCandles,
                    const bool isBuy, const double poiHigh, const double poiLow,
                    double &top, double &bottom, const MqlRates &data[])
{
   int n = ArraySize(data);
   if(wickIndex < 0 || wickIndex >= n || confirmIndex < 0 || confirmIndex >= n)
   {
      top = poiHigh;
      bottom = poiLow;
      return;
   }

   if(isBuy)
   {
      bottom = poiLow;
      top    = poiHigh;
      for(int i = 1; i <= maxCandles; i++)
      {
         int shift = confirmIndex - i;
         if(shift < 0)
            break;
         if(shift >= wickIndex)
            continue;
         if(data[shift].high > top)
            top = data[shift].high;
      }
   }
   else
   {
      top    = poiHigh;
      bottom = poiLow;
      for(int i = 1; i <= maxCandles; i++)
      {
         int shift = confirmIndex - i;
         if(shift < 0)
            break;
         if(shift >= wickIndex)
            continue;
         if(data[shift].low < bottom)
            bottom = data[shift].low;
      }
   }
}

//+------------------------------------------------------------------+
//| The candles between POI and confirmation must respect the POI    |
//+------------------------------------------------------------------+
bool LR_ValidatePOI(const int wickIndex, const int confirmIndex, const int minCandles,
                    const bool isBuy, const double poiLow, const double poiHigh,
                    const MqlRates &data[])
{
   int n = ArraySize(data);
   if(wickIndex < 0 || wickIndex >= n || confirmIndex < 0 || confirmIndex >= n)
      return false;

   for(int i = 1; i <= minCandles; i++)
   {
      int shift = confirmIndex - i;
      if(shift < 0)
         return false;
      if(shift >= wickIndex)
         continue;

      if(isBuy)
      {
         if(data[shift].low < poiLow)
            return false;
      }
      else
      {
         if(data[shift].high > poiHigh)
            return false;
      }
   }
   return true;
}

//+------------------------------------------------------------------+
//| Liquidity grab: the first candle trading beyond the POI, at      |
//| least minCandles after the confirmation. A wick is enough.       |
//| Returns the grab index (series order), or -1.                    |
//+------------------------------------------------------------------+
int LR_FindGrab(const int confirmIndex, const int minCandles, const bool isBuy,
                const double poiLow, const double poiHigh,
                const MqlRates &data[], const int minShift)
{
   int n = ArraySize(data);
   if(n == 0 || confirmIndex < 0 || confirmIndex >= n)
      return -1;

   for(int i = minCandles; i < n; i++)
   {
      int shift = confirmIndex - i;
      if(shift < minShift)
         break;

      if(isBuy)
      {
         if(data[shift].low < poiLow)
            return shift;
      }
      else
      {
         if(data[shift].high > poiHigh)
            return shift;
      }
   }
   return -1;
}

//+------------------------------------------------------------------+
//| Violation: a close beyond the far border, from the candle just   |
//| after the confirmation onward. Returns the first violation       |
//| index (earliest in time), or -1.                                 |
//+------------------------------------------------------------------+
int LR_FindViolation(const int confirmIndex, const bool isBuy,
                     const double top, const double bottom,
                     const MqlRates &data[], const int minShift)
{
   int n = ArraySize(data);
   if(n == 0 || confirmIndex < 0 || confirmIndex >= n)
      return -1;

   for(int i = 1; i < n; i++)
   {
      int shift = confirmIndex - i;
      if(shift < minShift)
         break;

      if(isBuy)
      {
         if(data[shift].close > top)
            return shift;
      }
      else
      {
         if(data[shift].close < bottom)
            return shift;
      }
   }
   return -1;
}

//+------------------------------------------------------------------+
//| Index of the bar containing a given time, or -1                  |
//+------------------------------------------------------------------+
int LR_IndexByTime(const MqlRates &data[], const datetime t)
{
   int n = ArraySize(data);
   for(int i = 0; i < n; i++)
   {
      if(data[i].time == t)
         return i;
   }
   return -1;
}

#endif // LR_ANALYZER_MQH
