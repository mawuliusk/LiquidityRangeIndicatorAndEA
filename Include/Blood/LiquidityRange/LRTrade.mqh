//+------------------------------------------------------------------+
//| LRTrade.mqh                                                      |
//| Position sizing, order placement and stop handling.               |
//+------------------------------------------------------------------+
#ifndef LR_TRADE_MQH
#define LR_TRADE_MQH

#include <Trade\Trade.mqh>
#include "LRCommon.mqh"

CTrade   g_trade;
long     g_lrMagic = 0;

//+------------------------------------------------------------------+
//| Tick value used for a losing position                            |
//+------------------------------------------------------------------+
double LR_TickValueLoss(const string symbol)
{
   double v = SymbolInfoDouble(symbol, SYMBOL_TRADE_TICK_VALUE_LOSS);
   if(v <= 0.0)
      v = SymbolInfoDouble(symbol, SYMBOL_TRADE_TICK_VALUE);
   return v;
}

//+------------------------------------------------------------------+
//| Money lost per lot for a given stop distance                     |
//+------------------------------------------------------------------+
double LR_LossPerLot(const string symbol, const double slDistance)
{
   double tickSize = SymbolInfoDouble(symbol, SYMBOL_TRADE_TICK_SIZE);
   double tickVal  = LR_TickValueLoss(symbol);
   if(tickSize <= 0.0 || tickVal <= 0.0 || slDistance <= 0.0)
      return 0.0;
   return (slDistance / tickSize) * tickVal;
}

//+------------------------------------------------------------------+
//| Lots for a money risk, rounded down to the volume step           |
//+------------------------------------------------------------------+
double LR_CalcLots(const string symbol, const double riskMoney, const double slDistance)
{
   double lossPerLot = LR_LossPerLot(symbol, slDistance);
   if(lossPerLot <= 0.0 || riskMoney <= 0.0)
      return 0.0;

   double step = SymbolInfoDouble(symbol, SYMBOL_VOLUME_STEP);
   double vmin = SymbolInfoDouble(symbol, SYMBOL_VOLUME_MIN);
   double vmax = SymbolInfoDouble(symbol, SYMBOL_VOLUME_MAX);
   if(step <= 0.0)
      step = 0.01;

   double lots = MathFloor(riskMoney / lossPerLot / step) * step;
   if(lots < vmin)
      lots = vmin;
   if(lots > vmax)
      lots = vmax;

   return NormalizeDouble(lots, 2);
}

//+------------------------------------------------------------------+
//| Realized money risk of a lot size                                |
//+------------------------------------------------------------------+
double LR_MoneyRisk(const string symbol, const double lots, const double slDistance)
{
   return LR_LossPerLot(symbol, slDistance) * lots;
}

//+------------------------------------------------------------------+
//| Widen a stop to respect the broker's minimum distance            |
//+------------------------------------------------------------------+
double LR_ApplyStopLevel(const string symbol, const bool isBuy,
                         const double refPrice, const double sl)
{
   double point = SymbolInfoDouble(symbol, SYMBOL_POINT);
   long   stops = SymbolInfoInteger(symbol, SYMBOL_TRADE_STOPS_LEVEL);
   double minDist = (double)stops * point;

   if(minDist <= 0.0 || point <= 0.0)
      return LR_NormalizePrice(symbol, sl);

   double dist = MathAbs(refPrice - sl);
   if(dist >= minDist)
      return LR_NormalizePrice(symbol, sl);

   double widened = isBuy ? refPrice - minDist : refPrice + minDist;
   return LR_NormalizePrice(symbol, widened);
}

//+------------------------------------------------------------------+
//| Find the position ticket for a symbol/direction with our magic   |
//+------------------------------------------------------------------+
ulong LR_FindPositionTicket(const string symbol, const bool isBuy, const long magic)
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0 || !PositionSelectByTicket(ticket))
         continue;

      if(PositionGetString(POSITION_SYMBOL) != symbol)
         continue;
      if(PositionGetInteger(POSITION_MAGIC) != magic)
         continue;

      bool posBuy = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY);
      if(posBuy == isBuy)
         return ticket;
   }
   return 0;
}

//+------------------------------------------------------------------+
//| Place a market order with server-side SL and TP                  |
//+------------------------------------------------------------------+
bool LR_OpenMarket(const string symbol, const bool isBuy, const double lots,
                   const double sl, const double tp, const string comment,
                   ulong &ticketOut)
{
   ticketOut = 0;
   if(lots <= 0.0)
      return false;

   g_trade.SetExpertMagicNumber(g_lrMagic);
   g_trade.SetDeviationInPoints(SymbolInfoInteger(symbol, SYMBOL_SPREAD) + 30);
   g_trade.SetTypeFillingBySymbol(symbol);

   bool ok = isBuy ? g_trade.Buy(lots, symbol, 0.0, sl, tp, comment)
                   : g_trade.Sell(lots, symbol, 0.0, sl, tp, comment);
   if(!ok)
   {
      LR_Log(StringFormat("order failed %s %s retcode=%u",
                          symbol, isBuy ? "BUY" : "SELL", g_trade.ResultRetcode()));
      return false;
   }

   uint rc = g_trade.ResultRetcode();
   if(rc != TRADE_RETCODE_DONE && rc != TRADE_RETCODE_PLACED &&
      rc != TRADE_RETCODE_DONE_PARTIAL)
   {
      LR_Log(StringFormat("order rejected %s retcode=%u (%s)",
                          symbol, rc, g_trade.ResultRetcodeDescription()));
      return false;
   }

   ticketOut = LR_FindPositionTicket(symbol, isBuy, g_lrMagic);
   return (ticketOut != 0);
}

//+------------------------------------------------------------------+
//| Modify server-side stops                                         |
//+------------------------------------------------------------------+
bool LR_ModifyStops(const ulong ticket, const double sl, const double tp)
{
   if(!PositionSelectByTicket(ticket))
      return false;

   double curSl = PositionGetDouble(POSITION_SL);
   double curTp = PositionGetDouble(POSITION_TP);

   if(MathAbs(curSl - sl) < SymbolInfoDouble(PositionGetString(POSITION_SYMBOL), SYMBOL_POINT) / 2.0 &&
      MathAbs(curTp - tp) < SymbolInfoDouble(PositionGetString(POSITION_SYMBOL), SYMBOL_POINT) / 2.0)
      return true;

   if(!g_trade.PositionModify(ticket, sl, tp))
   {
      LR_Log(StringFormat("modify failed ticket=%I64u retcode=%u",
                          ticket, g_trade.ResultRetcode()));
      return false;
   }
   return true;
}

#endif // LR_TRADE_MQH
