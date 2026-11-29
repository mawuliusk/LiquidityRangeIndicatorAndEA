//+------------------------------------------------------------------+
//| LRDraw.mqh                                                       |
//| Range rendering and overlap filtering, ported from the indicator  |
//| (FilterOverlappingRangesGrouped / DrawRangeRectangle).            |
//+------------------------------------------------------------------+
#ifndef LR_DRAW_MQH
#define LR_DRAW_MQH

#include "LRCommon.mqh"

//+------------------------------------------------------------------+
//| Per-chart drawing configuration                                  |
//+------------------------------------------------------------------+
struct LRDrawStyle
{
   string          prefix;       // "LREA_SYMBOL_"
   ENUM_TIMEFRAMES chartTF;
   color           buy;
   color           sell;
   color           paleBuy;
   color           paleSell;
   color           ltf;
   bool            labels;
};

//+------------------------------------------------------------------+
//| Right edge of the rectangle                                      |
//+------------------------------------------------------------------+
datetime LR_RangeDrawEnd(const LRRange &r)
{
   if(r.violated && r.violationTime > 0)
      return r.violationTime;
   if(r.retired && r.windowEnd > 0 && r.windowEnd < TimeCurrent())
      return r.windowEnd;
   return TimeCurrent();
}

//+------------------------------------------------------------------+
//| Overlap filter, same rule as the indicator: group by timeframe,  |
//| keep the strongest range (buy: lowest bottom, sell: highest top). |
//| Improvement over the indicator: the tolerance uses the range's    |
//| own timeframe instead of the chart's.                            |
//+------------------------------------------------------------------+
void LR_FilterOverlaps(LRRange &ranges[], int &count, const bool isBuy, const int overlapCandles)
{
   if(count <= 1)
      return;

   int order[];
   ArrayResize(order, count);
   for(int i = 0; i < count; i++)
      order[i] = i;

   for(int i = 0; i < count - 1; i++)
   {
      for(int j = i + 1; j < count; j++)
      {
         int a = order[i];
         int b = order[j];
         int cmp = StringCompare(ranges[a].tfStr, ranges[b].tfStr);
         if(cmp > 0 || (cmp == 0 && ranges[a].poiTime > ranges[b].poiTime))
         {
            int t = order[i];
            order[i] = order[j];
            order[j] = t;
         }
      }
   }

   bool keep[];
   ArrayResize(keep, count);
   ArrayInitialize(keep, true);

   int i = 0;
   while(i < count)
   {
      string tf = ranges[order[i]].tfStr;
      int groupStart = i;
      while(i < count && ranges[order[i]].tfStr == tf)
         i++;
      int groupEnd = i;

      if(groupEnd - groupStart <= 1)
         continue;

      for(int a = groupStart; a < groupEnd; a++)
      {
         int ia = order[a];
         if(!keep[ia])
            continue;

         for(int b = a + 1; b < groupEnd; b++)
         {
            int ib = order[b];
            if(!keep[ib])
               continue;

            long iStart = (long)ranges[ia].poiTime;
            long iEnd   = (long)LR_RangeDrawEnd(ranges[ia]);
            long jStart = (long)ranges[ib].poiTime;
            long jEnd   = (long)LR_RangeDrawEnd(ranges[ib]);

            long tol = (long)overlapCandles * (long)PeriodSeconds(ranges[ia].tf);

            bool overlap = false;
            if(iEnd >= jStart && jEnd >= iStart)
            {
               long os = (iStart > jStart ? iStart : jStart);
               long oe = (iEnd   < jEnd   ? iEnd   : jEnd);
               if(oe - os > tol)
                  overlap = true;
            }

            if(overlap)
            {
               if(isBuy)
               {
                  if(ranges[ia].bottom <= ranges[ib].bottom)
                     keep[ib] = false;
                  else
                     keep[ia] = false;
               }
               else
               {
                  if(ranges[ia].top >= ranges[ib].top)
                     keep[ib] = false;
                  else
                     keep[ia] = false;
               }
            }
         }
      }
   }

   int n = 0;
   for(int k = 0; k < count; k++)
   {
      if(keep[k])
      {
         if(n != k)
            ranges[n] = ranges[k];
         n++;
      }
   }
   count = n;
   ArrayResize(ranges, n);
}

//+------------------------------------------------------------------+
//| One range: rectangle, grab arrow, timeframe label                |
//| Returns true when the rectangle object was created.              |
//+------------------------------------------------------------------+
bool LR_DrawOne(const LRRange &r, const int idx, const string type, const LRDrawStyle &st)
{
   int rs = PeriodSeconds(r.tf);
   int cs = PeriodSeconds(st.chartTF);

   int cat = 0;                       // 0 = chart timeframe, 1 = higher, 2 = lower
   if(rs > cs)
      cat = 1;
   else if(rs < cs)
      cat = 2;

   color c;
   if(cat == 0)
      c = r.isBuy ? st.buy : st.sell;
   else if(cat == 1)
      c = r.isBuy ? st.paleBuy : st.paleSell;
   else
      c = st.ltf;

   string name = st.prefix + type + IntegerToString(idx);

   datetime endT = LR_RangeDrawEnd(r);
   if(endT <= r.poiTime)
      endT = r.poiTime + rs;

   bool created = false;
   if(ObjectCreate(0, name, OBJ_RECTANGLE, 0, r.poiTime, r.top, endT, r.bottom))
   {
      created = true;
      ObjectSetInteger(0, name, OBJPROP_COLOR, c);
      ObjectSetInteger(0, name, OBJPROP_STYLE, r.grabbed ? STYLE_DASHDOT : STYLE_DOT);
      ObjectSetInteger(0, name, OBJPROP_WIDTH, r.grabbed ? 2 : 1);
      ObjectSetInteger(0, name, OBJPROP_FILL, false);
      ObjectSetInteger(0, name, OBJPROP_BACK, r.grabbed ? false : true);
      ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, name, OBJPROP_SELECTED, false);
      ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
   }

   //--- arrow at the liquidity grab: the moment the range became tradeable
   if(r.grabbed && r.grabTime > 0)
   {
      string arrowName = name + "_Arrow";
      string arrowText = r.isBuy ? "▲" : "▼";
      double arrowPrice = r.isBuy ? r.bottom : r.top;

      if(ObjectCreate(0, arrowName, OBJ_TEXT, 0, r.grabTime, arrowPrice))
      {
         ObjectSetString(0, arrowName, OBJPROP_TEXT, arrowText);
         ObjectSetInteger(0, arrowName, OBJPROP_COLOR, c);
         ObjectSetInteger(0, arrowName, OBJPROP_FONTSIZE, 14);
         ObjectSetString(0, arrowName, OBJPROP_FONT, "Arial");
         ObjectSetInteger(0, arrowName, OBJPROP_BACK, false);
         ObjectSetInteger(0, arrowName, OBJPROP_SELECTABLE, false);
      }
   }

   //--- timeframe label for ranges that are not on the chart timeframe
   if(st.labels && cat != 0)
   {
      string labelName = name + "_Label";
      double h = r.top - r.bottom;
      double labelPrice = r.isBuy ? r.bottom - h * 0.02 : r.top + h * 0.02;
      datetime labelTime = endT + 2 * cs;

      if(ObjectCreate(0, labelName, OBJ_TEXT, 0, labelTime, labelPrice))
      {
         ObjectSetString(0, labelName, OBJPROP_TEXT, r.tfStr);
         ObjectSetInteger(0, labelName, OBJPROP_COLOR, c);
         ObjectSetInteger(0, labelName, OBJPROP_FONTSIZE, 8);
         ObjectSetString(0, labelName, OBJPROP_FONT, "Arial");
         ObjectSetInteger(0, labelName, OBJPROP_BACK, false);
         ObjectSetInteger(0, labelName, OBJPROP_SELECTABLE, false);
      }
   }

   return created;
}

#endif // LR_DRAW_MQH
