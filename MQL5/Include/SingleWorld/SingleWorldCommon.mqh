//+------------------------------------------------------------------+
//|                                           SingleWorldCommon.mqh  |
//|  Shared types, event-log CSV I/O, text output and chart markers  |
//|  for the SingleWorld stress toolkit.                             |
//+------------------------------------------------------------------+
#ifndef SINGLEWORLD_COMMON_MQH
#define SINGLEWORLD_COMMON_MQH

//--- the Lab's own version (not the tested EA's). ONE constant, used by #property version, the dashboard caption,
//    the report header and the text report. Bump it when a release changes how verdicts are judged.
#define SW_LAB_VERSION   "1.10"
#define SW_EVENTS_FILE   "SingleWorld_Events.csv"
#define SW_VERDICT_FILE  "SingleWorld_Verdict.txt"
#define SW_OBJ_PREFIX    "SWW_"
#define SW_EVT_REGIME    "REGIME_CHANGE"
#define SW_EVT_SWAN      "BLACK_SWAN"
#define SW_CSV_FIELDS    12

//--- One row of SingleWorld_Events.csv
struct SWEvent
  {
   int               barIndex;      // bar index inside the synthetic world (0 = oldest)
   datetime          time;          // open time of that bar
   string            eventType;     // REGIME_CHANGE or BLACK_SWAN
   string            regimeLabel;   // regime the row belongs to / occurred in
   double            intensity;     // regime: volatility factor; swan: range+gap in multiples of avg bar range
   int               endBarIndex;   // last bar of the window (inclusive)
   datetime          endTime;       // window end (exclusive) = open time of last bar + bar seconds
   int               episodeId;     // black swan episode number (0 for regime rows)
   string            detail;        // MAIN_SHOCK_DOWN / MAIN_SHOCK_UP / SECONDARY_REVERSAL / SECONDARY_GAP / regime parameters
   int               barSeconds;    // timeframe length in seconds
   double            windowHigh;    // regime: segment high, swan: bar high (used for marker placement)
   double            windowLow;     // regime: segment low,  swan: bar low
  };

//+------------------------------------------------------------------+
bool SW_IsRegime(const SWEvent &e)    { return(e.eventType==SW_EVT_REGIME); }
bool SW_IsSwan(const SWEvent &e)      { return(e.eventType==SW_EVT_SWAN); }
bool SW_IsMainSwan(const SWEvent &e)  { return(e.eventType==SW_EVT_SWAN && StringFind(e.detail,"MAIN")==0); }

//+------------------------------------------------------------------+
//| Write the event log (MQL5/Files or Common/Files)                 |
//+------------------------------------------------------------------+
bool SW_WriteEvents(const SWEvent &ev[],const string fileName,const bool common,const int digits)
  {
   int flags=FILE_WRITE|FILE_CSV|FILE_ANSI;
   if(common)
      flags|=FILE_COMMON;
   ResetLastError();
   int h=FileOpen(fileName,flags,',');
   if(h==INVALID_HANDLE)
     {
      PrintFormat("SingleWorld: cannot write %s%s (error %d)",common?"[Common] ":"",fileName,GetLastError());
      return(false);
     }
   FileWrite(h,"BarIndex","Time","EventType","RegimeLabel","ShockIntensity","EndBarIndex",
             "EndTime","EpisodeId","Detail","BarSeconds","WindowHigh","WindowLow");
   for(int i=0;i<ArraySize(ev);i++)
     {
      FileWrite(h,
                IntegerToString(ev[i].barIndex),
                TimeToString(ev[i].time,TIME_DATE|TIME_SECONDS),
                ev[i].eventType,
                ev[i].regimeLabel,
                DoubleToString(ev[i].intensity,3),
                IntegerToString(ev[i].endBarIndex),
                TimeToString(ev[i].endTime,TIME_DATE|TIME_SECONDS),
                IntegerToString(ev[i].episodeId),
                ev[i].detail,
                IntegerToString(ev[i].barSeconds),
                DoubleToString(ev[i].windowHigh,digits),
                DoubleToString(ev[i].windowLow,digits));
     }
   FileClose(h);
   return(true);
  }

//+------------------------------------------------------------------+
bool SW_LoadEventsFrom(const string fileName,const bool common,SWEvent &ev[])
  {
   int flags=FILE_READ|FILE_CSV|FILE_ANSI|FILE_SHARE_READ;
   if(common)
      flags|=FILE_COMMON;
   int h=FileOpen(fileName,flags,',');
   if(h==INVALID_HANDLE)
      return(false);
   ArrayResize(ev,0);
//--- skip header
   for(int k=0;k<SW_CSV_FIELDS && !FileIsEnding(h);k++)
      FileReadString(h);
   while(!FileIsEnding(h))
     {
      string f[SW_CSV_FIELDS];
      for(int k=0;k<SW_CSV_FIELDS;k++)
         f[k]=(FileIsEnding(h) ? "" : FileReadString(h));
      if(StringLen(f[0])==0 || StringLen(f[2])==0)
         continue;
      SWEvent e;
      e.barIndex   =(int)StringToInteger(f[0]);
      e.time       =StringToTime(f[1]);
      e.eventType  =f[2];
      e.regimeLabel=f[3];
      e.intensity  =StringToDouble(f[4]);
      e.endBarIndex=(int)StringToInteger(f[5]);
      e.endTime    =StringToTime(f[6]);
      e.episodeId  =(int)StringToInteger(f[7]);
      e.detail     =f[8];
      e.barSeconds =(int)StringToInteger(f[9]);
      e.windowHigh =StringToDouble(f[10]);
      e.windowLow  =StringToDouble(f[11]);
      int n=ArraySize(ev);
      ArrayResize(ev,n+1);
      ev[n]=e;
     }
   FileClose(h);
   return(ArraySize(ev)>0);
  }

//+------------------------------------------------------------------+
//| Load events: MQL5/Files first, then Common/Files (tester agents) |
//+------------------------------------------------------------------+
bool SW_LoadEvents(const string fileName,SWEvent &ev[],string &where)
  {
   if(SW_LoadEventsFrom(fileName,false,ev))
     {
      where="MQL5\\Files\\"+fileName;
      return(true);
     }
   if(SW_LoadEventsFrom(fileName,true,ev))
     {
      where="Common\\Files\\"+fileName;
      return(true);
     }
   where="";
   return(false);
  }

//--- digits-only string -> ulong (seeds exceed LONG_MAX)
ulong SW_ParseULong(const string s)
  {
   ulong v=0;
   for(int i=0;i<StringLen(s);i++)
     {
      ushort ch=StringGetCharacter(s,i);
      if(ch<'0' || ch>'9')
         continue;
      v=v*10+(ulong)(ch-'0');
     }
   return(v);
  }

//+------------------------------------------------------------------+
bool SW_WriteText(const string fileName,const string text,const bool common)
  {
   int flags=FILE_WRITE|FILE_TXT|FILE_ANSI;
   if(common)
      flags|=FILE_COMMON;
   ResetLastError();
   int h=FileOpen(fileName,flags);
   if(h==INVALID_HANDLE)
     {
      PrintFormat("SingleWorld: cannot write %s%s (error %d)",common?"[Common] ":"",fileName,GetLastError());
      return(false);
     }
   string lines[];
   int n=StringSplit(text,'\n',lines);
   for(int i=0;i<n;i++)
      FileWriteString(h,lines[i]+"\r\n");
   FileClose(h);
   return(true);
  }

//+------------------------------------------------------------------+
//| Reuse an open chart of the symbol, or open a new one             |
//+------------------------------------------------------------------+
long SW_FindOrOpenChart(const string name,const ENUM_TIMEFRAMES tf)
  {
   long id=ChartFirst();
   while(id>=0)
     {
      if(ChartSymbol(id)==name)
        {
         if(ChartPeriod(id)!=tf)
            ChartSetSymbolPeriod(id,name,tf);
         return(id);
        }
      id=ChartNext(id);
     }
   return(ChartOpen(name,tf));
  }

//--- PERIOD_M15 -> "M15"
string SW_TfName(const ENUM_TIMEFRAMES tf)
  {
   string s=EnumToString(tf);
   return(StringFind(s,"PERIOD_")==0 ? StringSubstr(s,7) : s);
  }

//--- timeframe from bar length in seconds (falls back to the current chart period)
ENUM_TIMEFRAMES SW_TimeframeFromSeconds(const int sec)
  {
   ENUM_TIMEFRAMES all[]={PERIOD_M1,PERIOD_M2,PERIOD_M3,PERIOD_M4,PERIOD_M5,PERIOD_M6,PERIOD_M10,PERIOD_M12,PERIOD_M15,
                          PERIOD_M20,PERIOD_M30,PERIOD_H1,PERIOD_H2,PERIOD_H3,PERIOD_H4,PERIOD_H6,PERIOD_H8,PERIOD_H12,
                          PERIOD_D1,PERIOD_W1,PERIOD_MN1};
   for(int i=0;i<ArraySize(all);i++)
      if(PeriodSeconds(all[i])==sec)
         return(all[i]);
   return((ENUM_TIMEFRAMES)_Period);
  }

//+------------------------------------------------------------------+
color SW_RegimeColor(const string label)
  {
   if(label=="QUIET_RANGE")
      return(clrDodgerBlue);
   if(label=="HIGH_VOL_EXPANSION")
      return(clrOrange);
   if(label=="TREND_UP")
      return(clrLimeGreen);
   if(label=="TREND_DOWN")
      return(clrTomato);
   return(clrSilver);
  }

//+------------------------------------------------------------------+
void SW_ObjStyle(const long cid,const string name,const color clr,const string tip,const bool back)
  {
   ObjectSetInteger(cid,name,OBJPROP_COLOR,clr);
   ObjectSetInteger(cid,name,OBJPROP_SELECTABLE,false);
   ObjectSetInteger(cid,name,OBJPROP_HIDDEN,true);
   ObjectSetInteger(cid,name,OBJPROP_BACK,back);
   ObjectSetString(cid,name,OBJPROP_TOOLTIP,tip);
  }

//+------------------------------------------------------------------+
void SW_Text(const long cid,const string name,const datetime t,const double price,const string text,
             const color clr,const int size,const ENUM_ANCHOR_POINT anchor,const string tip)
  {
   if(!ObjectCreate(cid,name,OBJ_TEXT,0,t,price))
      return;
   ObjectSetString(cid,name,OBJPROP_TEXT,text);
   ObjectSetString(cid,name,OBJPROP_FONT,"Arial Black");
   ObjectSetInteger(cid,name,OBJPROP_FONTSIZE,size);
   ObjectSetInteger(cid,name,OBJPROP_ANCHOR,anchor);
   SW_ObjStyle(cid,name,clr,tip,false);
  }

//+------------------------------------------------------------------+
//| Draw regime windows and black swan markers. Returns object count |
//+------------------------------------------------------------------+
int SW_DrawMarkers(const long cid,const SWEvent &ev[])
  {
   ObjectsDeleteAll(cid,SW_OBJ_PREFIX);
   int created=0;
   int regimeNo=0;
   for(int i=0;i<ArraySize(ev);i++)
     {
      int barSec=MathMax(ev[i].barSeconds,60);
      datetime lastBar=(datetime)(ev[i].endTime-barSec);
      double   range=MathMax(ev[i].windowHigh-ev[i].windowLow,SymbolInfoDouble(ChartSymbol(cid),SYMBOL_POINT));

      if(SW_IsRegime(ev[i]))
        {
         regimeNo++;
         string base=SW_OBJ_PREFIX+"REG_"+IntegerToString(regimeNo);
         color  clr=SW_RegimeColor(ev[i].regimeLabel);
         double pad=range*0.03;
         string tip=StringFormat("Regime %d: %s | bars %d-%d | %s",regimeNo,ev[i].regimeLabel,
                                 ev[i].barIndex,ev[i].endBarIndex,ev[i].detail);
         if(ObjectCreate(cid,base+"_START",OBJ_VLINE,0,ev[i].time,0))
           {
            ObjectSetInteger(cid,base+"_START",OBJPROP_WIDTH,2);
            ObjectSetInteger(cid,base+"_START",OBJPROP_STYLE,STYLE_SOLID);
            SW_ObjStyle(cid,base+"_START",clr,"START "+tip,true);
            created++;
           }
         if(ObjectCreate(cid,base+"_END",OBJ_VLINE,0,lastBar,0))
           {
            ObjectSetInteger(cid,base+"_END",OBJPROP_STYLE,STYLE_DOT);
            SW_ObjStyle(cid,base+"_END",clr,"END "+tip,true);
            created++;
           }
         if(ObjectCreate(cid,base+"_BOX",OBJ_RECTANGLE,0,ev[i].time,ev[i].windowHigh+pad,lastBar,ev[i].windowLow-pad))
           {
            ObjectSetInteger(cid,base+"_BOX",OBJPROP_FILL,false);
            ObjectSetInteger(cid,base+"_BOX",OBJPROP_STYLE,STYLE_DOT);
            SW_ObjStyle(cid,base+"_BOX",clr,tip,true);
            created++;
           }
         SW_Text(cid,base+"_LBL",ev[i].time,ev[i].windowHigh+pad,
                 StringFormat(" R%d %s",regimeNo,ev[i].regimeLabel),clr,9,ANCHOR_LEFT_LOWER,tip);
         created++;
        }
      else
         if(SW_IsMainSwan(ev[i]))
           {
            string base=SW_OBJ_PREFIX+"SWAN_"+IntegerToString(ev[i].episodeId);
            string tip=StringFormat("BLACK SWAN #%d | %s | intensity x%.2f | window bars %d-%d",
                                    ev[i].episodeId,ev[i].detail,ev[i].intensity,ev[i].barIndex,ev[i].endBarIndex);
            double pad=range*0.12;
            if(ObjectCreate(cid,base+"_LINE",OBJ_VLINE,0,ev[i].time,0))
              {
               ObjectSetInteger(cid,base+"_LINE",OBJPROP_STYLE,STYLE_DASH);
               SW_ObjStyle(cid,base+"_LINE",clrMagenta,tip,true);
               created++;
              }
            if(ObjectCreate(cid,base+"_ARROW",OBJ_ARROW,0,ev[i].time,ev[i].windowHigh+pad))
              {
               ObjectSetInteger(cid,base+"_ARROW",OBJPROP_ARROWCODE,234);
               ObjectSetInteger(cid,base+"_ARROW",OBJPROP_ANCHOR,ANCHOR_BOTTOM);
               ObjectSetInteger(cid,base+"_ARROW",OBJPROP_WIDTH,3);
               SW_ObjStyle(cid,base+"_ARROW",clrMagenta,tip,false);
               created++;
              }
            SW_Text(cid,base+"_LBL",ev[i].time,ev[i].windowHigh+pad*3.0,
                    StringFormat("SWAN #%d x%.1f",ev[i].episodeId,ev[i].intensity),clrMagenta,11,ANCHOR_LOWER,tip);
            created++;
            if(ev[i].endBarIndex>ev[i].barIndex &&
               ObjectCreate(cid,base+"_AFTER",OBJ_VLINE,0,lastBar,0))
              {
               ObjectSetInteger(cid,base+"_AFTER",OBJPROP_STYLE,STYLE_DOT);
               SW_ObjStyle(cid,base+"_AFTER",clrMagenta,"End of aftermath window, "+tip,true);
               created++;
              }
           }
         else
            if(SW_IsSwan(ev[i]))
              {
               string name=SW_OBJ_PREFIX+"SPIKE_"+IntegerToString(ev[i].episodeId)+"_"+IntegerToString(ev[i].barIndex);
               string txt=(StringFind(ev[i].detail,"GAP")>=0 ? "gap" : "spike");
               SW_Text(cid,name,ev[i].time,ev[i].windowHigh+range*0.10,txt,clrOrange,8,ANCHOR_LOWER,
                       StringFormat("Secondary shock (episode %d): %s x%.2f",ev[i].episodeId,ev[i].detail,ev[i].intensity));
               created++;
              }
     }
   ChartRedraw(cid);
   return(created);
  }

#endif // SINGLEWORLD_COMMON_MQH
//+------------------------------------------------------------------+
