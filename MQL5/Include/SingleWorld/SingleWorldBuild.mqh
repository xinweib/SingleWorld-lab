//+------------------------------------------------------------------+
//|                                            SingleWorldBuild.mqh  |
//|  Builds the synthetic world and publishes it as a custom symbol: |
//|  generation -> M1 expansion (+ exact re-aggregation check) ->    |
//|  real-history warm-up -> custom symbol -> events CSV -> markers. |
//|  Used by the SingleWorld Lab EA. Returns a result struct instead |
//|  of printing to the chart, so a dashboard can display it.        |
//+------------------------------------------------------------------+
#ifndef SINGLEWORLD_BUILD_MQH
#define SINGLEWORLD_BUILD_MQH

#include "SingleWorldGenerator.mqh"

#define SW_STATE_FILE      "SingleWorld_State.txt"
#define SW_DRIFT_WARN_PCT  40.0    // world price leaving +/-40% of its start price = unrealistic, warn
#define SW_MIN_REGIME_BARS 100     // a regime shorter than this is noise, not a market condition
#define SW_SYMBOL_MARK     "SingleWorld"   // SYMBOL_BASIS of custom symbols this Lab created

//+------------------------------------------------------------------+
//| Percent settings -> counts for a world of `bars` bars            |
//|  swanPct      : % of the stress period inside shock windows      |
//|                 (shock bar + aftermath). Ceiling: shocks need     |
//|                 spacing, max (A+1)/(2.5(A+2)) ~ 34% for A=5.      |
//|  regimeLenPct : how long each regime lasts, % of the world        |
//+------------------------------------------------------------------+
double SW_MaxSwanPct(const int aftermath)
  {
   int A=MathMax(0,aftermath);
   return(100.0*(A+1)/(2.5*(A+2)));
  }

int SW_SwanCountFromPct(const double pct,const int bars,const int aftermath)
  {
   if(pct<=0 || bars<=0)
      return(0);
   int A=MathMax(0,aftermath);
   return(MathMax(1,(int)MathRound(MathMin(pct,SW_MaxSwanPct(A))/100.0*bars/(A+1))));
  }

int SW_SegmentsFromPct(const double pct,const int bars)
  {
   if(pct<=0)
      return(1);
   int k=(int)MathRound(100.0/pct);
   int maxK=MathMax(1,bars/SW_MIN_REGIME_BARS);
   return(MathMax(1,MathMin(k,maxK)));
  }

struct SWBuildParams
  {
   string               sourceSymbol;
   ENUM_TIMEFRAMES      timeframe;
   string               customSymbol;
   int                  lookbackBars;
   ulong                seed;
   ENUM_SW_PERTURBATION mode;
   int                  blockSize;
   int                  warmupDays;
   bool                 regimes;
   double               regimeLenPct;    // each regime lasts this % of the world (33 = 3 regimes)
   double               regimeVolMult;
   double               regimeDriftShift;
   bool                 swans;
   double               swanPct;         // % of the stress period inside shock windows
   double               swanMult;
   double               swanSpikeProb;
   int                  swanAftermath;
   bool                 drawMarkers;
   bool                 cloneRealData;   // diagnostic: real data under the custom name
  };

struct SWBuildResult
  {
   bool              ok;
   bool              isClone;
   string            message;        // error text, or one-line success summary
   string            warning;        // non-fatal issue (e.g. unrealistic drift, no warm-up)
   string            symbol;
   string            source;
   ENUM_TIMEFRAMES   timeframe;
   datetime          worldFrom;      // first world bar (tester From)
   datetime          worldTo;        // last world bar  (tester To)
   int               worldBars;
   int               m1Bars;
   int               warmBars;
   datetime          warmFrom;
   ulong             seed;
   string            mode;
   int               regimes;
   int               swans;
   int               secondary;
   double            swanPctActual;  // achieved % of the world under shock
   double            regimeLenActual;// achieved average regime length, % of the world
   int               sessions;
   double            startPrice;
   double            priceLow;
   double            priceHigh;
   double            maxDriftPct;
  };

//+------------------------------------------------------------------+
void SW_ResetResult(SWBuildResult &r)
  {
   r.ok=false;
   r.isClone=false;
   r.message="";
   r.warning="";
   r.symbol="";
   r.source="";
   r.timeframe=PERIOD_CURRENT;
   r.worldFrom=0;
   r.worldTo=0;
   r.worldBars=0;
   r.m1Bars=0;
   r.warmBars=0;
   r.warmFrom=0;
   r.seed=0;
   r.mode="";
   r.regimes=0;
   r.swans=0;
   r.secondary=0;
   r.swanPctActual=0;
   r.regimeLenActual=0;
   r.sessions=0;
   r.startPrice=0;
   r.priceLow=0;
   r.priceHigh=0;
   r.maxDriftPct=0;
  }

//+------------------------------------------------------------------+
//| Real M1 bars of a symbol in [from, to] (retries while the        |
//| terminal downloads history)                                      |
//+------------------------------------------------------------------+
int SW_CopyRealM1(const string symbol,const datetime from,const datetime to,MqlRates &out[])
  {
   ArrayResize(out,0);
   int got=-1;
   for(int attempt=0;attempt<10;attempt++)
     {
      ResetLastError();
      got=CopyRates(symbol,PERIOD_M1,from,to,out);
      if(got>0)
         break;
      Sleep(300);
     }
   return(got);
  }

//+------------------------------------------------------------------+
//| Real history as continuous M1 bars for [from, to]: real M1 where |
//| the terminal has it ("Max bars in chart" limits M1 to ~70 days   |
//| at 100000), before that real chart-timeframe bars expanded to M1 |
//+------------------------------------------------------------------+
int SW_RealSpanM1(CSingleWorldGenerator &gen,const string symbol,const ENUM_TIMEFRAMES tf,const datetime from,
                  const datetime to,const int digits,const double point,MqlRates &out[],string &how)
  {
   ArrayResize(out,0);
   how="";
   MqlRates m1[];
   int n1=SW_CopyRealM1(symbol,from,to,m1);
   if(n1<0)
      n1=0;
   datetime m1Start=(n1>0 ? m1[0].time : (datetime)(to+1));
   MqlRates older[];
   int no=0;
   if(m1Start>from+3*86400)
     {
      int barSec=PeriodSeconds(tf);
      MqlRates tfb[];
      int nt=-1;
      for(int attempt=0;attempt<10 && nt<=0;attempt++)
        {
         nt=CopyRates(symbol,tf,from,(datetime)(m1Start-1),tfb);
         if(nt<=0)
            Sleep(300);
        }
      //--- drop a chart bar that would overlap the first real M1 minute
      if(nt>0 && n1>0 && tfb[nt-1].time+barSec>m1Start)
         nt--;
      if(nt>0)
        {
         ArrayResize(tfb,nt);
         int step=1;
         no=gen.ExpandToM1(tfb,barSec,digits,point,older,step);
         how=StringFormat("%d %s bars expanded to M1",nt,EnumToString(tf));
        }
     }
   if(n1>0)
      how+=(how=="" ? "" : " + ")+StringFormat("%d real M1 bars",n1);
   ArrayResize(out,no+n1);
   if(no>0)
      ArrayCopy(out,older,0,0,no);
   if(n1>0)
      ArrayCopy(out,m1,no,0,n1);
   return(no+n1);
  }

//+------------------------------------------------------------------+
//| Replace all bars of the custom symbol, in 100k-bar chunks        |
//+------------------------------------------------------------------+
int SW_PublishRates(const string name,const MqlRates &bars[],string &err)
  {
   err="";
   CustomTicksDelete(name,0,LONG_MAX);
   CustomRatesDelete(name,0,D'3000.12.31');
   int total=ArraySize(bars),upd=0;
   const int chunk=100000;
   for(int s=0;s<total;s+=chunk)
     {
      MqlRates part[];
      int cnt=ArrayCopy(part,bars,0,s,MathMin(chunk,total-s));
      ResetLastError();
      if(CustomRatesUpdate(name,part)<0)
        {
         err=StringFormat("CustomRatesUpdate failed at M1 bar %d (error %d)",s,GetLastError());
         return(-1);
        }
      upd+=cnt;
     }
   return(upd);
  }

bool SW_LoadState(SWBuildResult &r);   // defined further down

//+------------------------------------------------------------------+
//| Create the custom symbol, or re-sync its specs to the source.    |
//| Returns the number of trade sessions copied, -1 on failure.      |
//+------------------------------------------------------------------+
int SW_EnsureCustomSymbol(const string name,const string origin,string &err)
  {
   err="";
   bool isCustom=false;
   bool existed=SymbolExist(name,isCustom);
   if(existed && !isCustom)
     {
      err="'"+name+"' already exists as a BROKER symbol. Choose another custom symbol name.";
      return(-1);
     }
//--- never overwrite someone else's custom symbol: only ones this Lab created (marked), or the last world built
//    (worlds from before the marker existed)
   if(existed && isCustom && SymbolInfoString(name,SYMBOL_BASIS)!=SW_SYMBOL_MARK)
     {
      SWBuildResult st;
      if(!(SW_LoadState(st) && st.symbol==name))
        {
         err="'"+name+"' is an existing custom symbol not created by SingleWorld Lab. Choose another name.";
         return(-1);
        }
     }
   if(!existed)
     {
      //--- same group as the source (e.g. "Metal" -> path Custom\Metal\NAME) so path checks look alike
      string group="SingleWorld";
      string opath=SymbolInfoString(origin,SYMBOL_PATH);
      int    slash=StringFind(opath,"\\");
      if(slash>0)
         group=StringSubstr(opath,0,slash);
      ResetLastError();
      if(!CustomSymbolCreate(name,group,origin))
        {
         err=StringFormat("CustomSymbolCreate(%s) failed (error %d)",name,GetLastError());
         return(-1);
        }
     }
//--- always (re)copy the trading specs from the source
   ENUM_SYMBOL_INFO_INTEGER ip[]={SYMBOL_DIGITS,SYMBOL_TRADE_CALC_MODE,SYMBOL_TRADE_MODE,SYMBOL_TRADE_EXEMODE,
                                  SYMBOL_TRADE_STOPS_LEVEL,SYMBOL_TRADE_FREEZE_LEVEL,SYMBOL_FILLING_MODE,SYMBOL_ORDER_MODE,
                                  SYMBOL_EXPIRATION_MODE,SYMBOL_SPREAD_FLOAT,SYMBOL_SPREAD,SYMBOL_SWAP_MODE,
                                  SYMBOL_SWAP_ROLLOVER3DAYS,SYMBOL_CHART_MODE};
   ENUM_SYMBOL_INFO_DOUBLE  dp[]={SYMBOL_POINT,SYMBOL_TRADE_TICK_SIZE,SYMBOL_TRADE_TICK_VALUE,SYMBOL_TRADE_CONTRACT_SIZE,
                                  SYMBOL_VOLUME_MIN,SYMBOL_VOLUME_MAX,SYMBOL_VOLUME_STEP,SYMBOL_VOLUME_LIMIT,
                                  SYMBOL_MARGIN_INITIAL,SYMBOL_MARGIN_MAINTENANCE,SYMBOL_MARGIN_HEDGED,
                                  SYMBOL_SWAP_LONG,SYMBOL_SWAP_SHORT};
   ENUM_SYMBOL_INFO_STRING  sp[]={SYMBOL_CURRENCY_BASE,SYMBOL_CURRENCY_PROFIT,SYMBOL_CURRENCY_MARGIN};
   for(int i=0;i<ArraySize(ip);i++)
      CustomSymbolSetInteger(name,ip[i],SymbolInfoInteger(origin,ip[i]));
   for(int i=0;i<ArraySize(dp);i++)
      CustomSymbolSetDouble(name,dp[i],SymbolInfoDouble(origin,dp[i]));
   for(int i=0;i<ArraySize(sp);i++)
      CustomSymbolSetString(name,sp[i],SymbolInfoString(origin,sp[i]));
//--- quote + trade sessions: EAs that check "is the market open" see a closed market without them
   int nSess=0;
   for(int d=0;d<7;d++)
     {
      ENUM_DAY_OF_WEEK day=(ENUM_DAY_OF_WEEK)d;
      for(uint s=0;s<16;s++)
        {
         datetime f=0,t=0;
         if(!SymbolInfoSessionQuote(origin,day,s,f,t))
            break;
         CustomSymbolSetSessionQuote(name,day,s,f,t);
        }
      for(uint s=0;s<16;s++)
        {
         datetime f=0,t=0;
         if(!SymbolInfoSessionTrade(origin,day,s,f,t))
            break;
         if(CustomSymbolSetSessionTrade(name,day,s,f,t))
            nSess++;
        }
     }
//--- keep the source's own description (gold EAs sometimes recognise the instrument by it)
   CustomSymbolSetString(name,SYMBOL_DESCRIPTION,SymbolInfoString(origin,SYMBOL_DESCRIPTION));
   CustomSymbolSetString(name,SYMBOL_BASIS,SW_SYMBOL_MARK);   // lets later builds recognise their own symbol
   PrintFormat("SingleWorld: copied specs and %d trade sessions from %s to %s",nSess,origin,name);
   return(nSess);
  }

//+------------------------------------------------------------------+
//| State file: what was last built (for the dashboard's Test tab)   |
//+------------------------------------------------------------------+
void SW_SaveState(const SWBuildResult &r)
  {
   string txt=StringFormat("symbol=%s\nsource=%s\ntimeframe=%d\nfrom=%I64d\nto=%I64d\nseed=%I64u\nclone=%d\n"
                           "bars=%d\nwarm=%d\nregimes=%d\nswans=%d\nlow=%.10g\nhigh=%.10g\nstart=%.10g",
                           r.symbol,r.source,(int)r.timeframe,(long)r.worldFrom,(long)r.worldTo,r.seed,(int)r.isClone,
                           r.worldBars,r.warmBars,r.regimes,r.swans,r.priceLow,r.priceHigh,r.startPrice);
   SW_WriteText(SW_STATE_FILE,txt,false);
  }

bool SW_LoadState(SWBuildResult &r)
  {
   SW_ResetResult(r);
   int h=FileOpen(SW_STATE_FILE,FILE_READ|FILE_TXT|FILE_ANSI|FILE_SHARE_READ);
   if(h==INVALID_HANDLE)
      return(false);
   while(!FileIsEnding(h))
     {
      string line=FileReadString(h);
      int eq=StringFind(line,"=");
      if(eq<=0)
         continue;
      string k=StringSubstr(line,0,eq),v=StringSubstr(line,eq+1);
      if(k=="symbol")         r.symbol=v;
      else if(k=="source")    r.source=v;
      else if(k=="timeframe") r.timeframe=(ENUM_TIMEFRAMES)StringToInteger(v);
      else if(k=="from")      r.worldFrom=(datetime)StringToInteger(v);
      else if(k=="to")        r.worldTo=(datetime)StringToInteger(v);
      else if(k=="seed")      r.seed=SW_ParseULong(v);   // StringToInteger caps seeds above LONG_MAX
      else if(k=="clone")     r.isClone=(StringToInteger(v)!=0);
      else if(k=="bars")      r.worldBars=(int)StringToInteger(v);
      else if(k=="warm")      r.warmBars=(int)StringToInteger(v);
      else if(k=="regimes")   r.regimes=(int)StringToInteger(v);
      else if(k=="swans")     r.swans=(int)StringToInteger(v);
      else if(k=="low")       r.priceLow=StringToDouble(v);
      else if(k=="high")      r.priceHigh=StringToDouble(v);
      else if(k=="start")     r.startPrice=StringToDouble(v);
     }
   FileClose(h);
   r.ok=(r.symbol!="" && r.worldFrom>0);
   return(r.ok);
  }

//+------------------------------------------------------------------+
//| DIAGNOSTIC: real data under the custom name. If the EA will not  |
//| trade this, it refuses the symbol itself, not the synthetic data |
//+------------------------------------------------------------------+
bool SW_BuildClone(const SWBuildParams &p,SWBuildResult &r)
  {
   SW_ResetResult(r);
   r.isClone=true;
   r.symbol=p.customSymbol;
   r.source=p.sourceSymbol;
   r.timeframe=p.timeframe;
   datetime lookStart=iTime(p.sourceSymbol,p.timeframe,MathMax(p.lookbackBars,50));
   if(lookStart==0)
      lookStart=TimeCurrent()-(datetime)((long)p.lookbackBars*PeriodSeconds(p.timeframe));
   datetime from=(datetime)(lookStart-(long)MathMax(p.warmupDays,0)*86400);
   CSingleWorldGenerator gen;
   ulong cloneSeed=GetMicrosecondCount()+1;
   gen.SeedRng(cloneSeed);
   MqlRates real[];
   string how;
   int got=SW_RealSpanM1(gen,p.sourceSymbol,p.timeframe,from,TimeCurrent(),
                         (int)SymbolInfoInteger(p.sourceSymbol,SYMBOL_DIGITS),SymbolInfoDouble(p.sourceSymbol,SYMBOL_POINT),real,how);
   if(got<=0)
     {
      r.message=StringFormat("No history for %s (error %d). Scroll its chart back once and retry.",p.sourceSymbol,GetLastError());
      return(false);
     }
   string err;
   r.sessions=SW_EnsureCustomSymbol(p.customSymbol,p.sourceSymbol,err);
   if(r.sessions<0)
     {
      r.message=err;
      return(false);
     }
   SymbolSelect(p.customSymbol,true);
   r.m1Bars=SW_PublishRates(p.customSymbol,real,err);
   if(r.m1Bars<=0)
     {
      r.message=err;
      return(false);
     }
   r.worldFrom=lookStart;
   r.worldTo=real[got-1].time;
   r.warmFrom=real[0].time;
   long cid=SW_FindOrOpenChart(p.customSymbol,p.timeframe);
   if(cid>0)
      ObjectsDeleteAll(cid,SW_OBJ_PREFIX);
   r.ok=true;
   r.message=StringFormat("DIAGNOSTIC CLONE: %s = real %s data (%s). Test where the EA traded on real %s.",
                          p.customSymbol,p.sourceSymbol,how,p.sourceSymbol);
   SW_SaveState(r);
   Print("SingleWorld: ",r.message);
   return(true);
  }

//+------------------------------------------------------------------+
//| Build the stress world                                           |
//+------------------------------------------------------------------+
bool SW_BuildWorld(const SWBuildParams &p,SWBuildResult &r)
  {
   if(p.cloneRealData)
      return(SW_BuildClone(p,r));
   SW_ResetResult(r);
   r.symbol=p.customSymbol;
   r.source=p.sourceSymbol;
   r.timeframe=p.timeframe;
   if(p.customSymbol=="" || p.customSymbol==p.sourceSymbol)
     {
      r.message="The custom symbol name must be set and differ from the source symbol ("+p.sourceSymbol+").";
      return(false);
     }
   if(p.lookbackBars<50)
     {
      r.message="Lookback bars must be at least 50.";
      return(false);
     }

//--- 1) generate
   SWGenConfig cfg;
   cfg.sourceSymbol     =p.sourceSymbol;
   cfg.timeframe        =p.timeframe;
   cfg.lookbackBars     =p.lookbackBars;
   cfg.seed             =p.seed;
   cfg.mode             =p.mode;
   cfg.blockSize        =MathMax(1,p.blockSize);
   cfg.regimes          =p.regimes;
   cfg.regimeSegments   =SW_SegmentsFromPct(p.regimeLenPct,p.lookbackBars);
   cfg.regimeVolMult    =MathMax(0.05,p.regimeVolMult);
   cfg.regimeDriftShift =p.regimeDriftShift;
   cfg.swans            =p.swans;
   cfg.swanCount        =SW_SwanCountFromPct(p.swanPct,p.lookbackBars,p.swanAftermath);
   cfg.swanMult         =MathMax(1.0,p.swanMult);
   cfg.swanSpikeProb    =MathMin(MathMax(p.swanSpikeProb,0.0),1.0);
   cfg.swanAftermath    =MathMax(0,p.swanAftermath);
   cfg.digits           =(int)SymbolInfoInteger(p.sourceSymbol,SYMBOL_DIGITS);
   cfg.point            =SymbolInfoDouble(p.sourceSymbol,SYMBOL_POINT);

   CSingleWorldGenerator gen;
   MqlRates rates[];
   SWEvent  events[];
   if(!gen.Build(cfg,rates,events))
     {
      r.message="Generation failed: "+gen.LastError();
      return(false);
     }
   int nb=ArraySize(rates);
   r.seed=gen.SeedUsed();
   r.mode=EnumToString(p.mode);
   r.worldBars=nb;
   r.worldFrom=rates[0].time;
   r.worldTo=rates[nb-1].time;

//--- 2) OHLC geometry + price range
   int bad=0;
   r.priceLow=rates[0].low;
   r.priceHigh=rates[0].high;
   for(int i=0;i<nb;i++)
     {
      if(rates[i].high<MathMax(rates[i].open,rates[i].close) || rates[i].low>MathMin(rates[i].open,rates[i].close) || rates[i].low<=0)
         bad++;
      r.priceLow=MathMin(r.priceLow,rates[i].low);
      r.priceHigh=MathMax(r.priceHigh,rates[i].high);
     }
   if(bad>0)
     {
      r.message=StringFormat("%d bars failed OHLC validation. Aborted.",bad);
      return(false);
     }
   r.startPrice=rates[0].open;
   if(r.startPrice>0)
      r.maxDriftPct=100.0*MathMax(r.priceHigh/r.startPrice-1.0,1.0-r.priceLow/r.startPrice);
   if(r.maxDriftPct>SW_DRIFT_WARN_PCT)
      r.warning=StringFormat("Price strays %.0f%% from its start (%.2f to %.2f). Unrealistic: rebuild with a new seed.",
                             r.maxDriftPct,r.priceLow,r.priceHigh);

//--- 3) continuous M1 bars + exact re-aggregation check
   int barSec=PeriodSeconds(p.timeframe);
   MqlRates m1[];
   int stepMin=1;
   int nm1=gen.ExpandToM1(rates,barSec,cfg.digits,cfg.point,m1,stepMin);
   if(nm1<=0)
     {
      r.message="M1 expansion failed.";
      return(false);
     }
   int mismatch=0,k=0;
   for(int i=0;i<nb;i++)
     {
      datetime tEnd=(i<nb-1 ? rates[i+1].time : (datetime)(rates[i].time+barSec));
      if(k>=nm1 || m1[k].time!=rates[i].time)
        { mismatch++; continue; }
      double o=m1[k].open,h=m1[k].high,l=m1[k].low,c=m1[k].close;
      while(k<nm1 && m1[k].time<tEnd)
        {
         if(m1[k].high<MathMax(m1[k].open,m1[k].close) || m1[k].low>MathMin(m1[k].open,m1[k].close))
            mismatch++;
         h=MathMax(h,m1[k].high);
         l=MathMin(l,m1[k].low);
         c=m1[k].close;
         k++;
        }
      double tol=cfg.point*0.5;
      if(MathAbs(o-rates[i].open)>tol || MathAbs(h-rates[i].high)>tol || MathAbs(l-rates[i].low)>tol || MathAbs(c-rates[i].close)>tol)
         mismatch++;
     }
   if(mismatch>0)
     {
      r.message=StringFormat("%d bars failed the M1 re-aggregation check. Aborted.",mismatch);
      return(false);
     }
   r.m1Bars=nm1;

//--- 4) real-history warm-up in front of the world (seamless: the world starts from the real close)
   MqlRates warm[];
   int nWarm=0;
   if(p.warmupDays>0)
     {
      string how;
      nWarm=SW_RealSpanM1(gen,p.sourceSymbol,p.timeframe,(datetime)(rates[0].time-(long)p.warmupDays*86400),
                          (datetime)(rates[0].time-1),cfg.digits,cfg.point,warm,how);
      if(nWarm<=0)
        {
         nWarm=0;
         string w="No real history for warm-up. The EA starts with almost no history.";
         r.warning=(r.warning=="" ? w : r.warning+" "+w);
        }
      else
        {
         r.warmFrom=warm[0].time;
         PrintFormat("SingleWorld: warm-up %s to %s = %s",TimeToString(warm[0].time,TIME_DATE),
                     TimeToString(warm[nWarm-1].time,TIME_DATE),how);
        }
     }
   r.warmBars=nWarm;
   MqlRates all[];
   ArrayResize(all,nWarm+nm1);
   if(nWarm>0)
      ArrayCopy(all,warm,0,0,nWarm);
   ArrayCopy(all,m1,nWarm,0,nm1);

//--- 5) publish
   string err;
   r.sessions=SW_EnsureCustomSymbol(p.customSymbol,p.sourceSymbol,err);
   if(r.sessions<0)
     {
      r.message=err;
      return(false);
     }
   SymbolSelect(p.customSymbol,true);
   if(SW_PublishRates(p.customSymbol,all,err)<=0)
     {
      r.message=err;
      return(false);
     }

//--- 6) events CSV (MQL5/Files + Common/Files) and markers
   SW_WriteEvents(events,SW_EVENTS_FILE,false,cfg.digits);
   SW_WriteEvents(events,SW_EVENTS_FILE,true,cfg.digits);
   for(int i=0;i<ArraySize(events);i++)
     {
      if(SW_IsRegime(events[i]))
         r.regimes++;
      else
         if(SW_IsMainSwan(events[i]))
            r.swans++;
         else
            r.secondary++;
     }
   int A=MathMax(0,p.swanAftermath);
   r.swanPctActual  =(nb>0 ? 100.0*r.swans*(A+1)/nb : 0.0);
   r.regimeLenActual=(r.regimes>0 ? 100.0/r.regimes : 0.0);
   if(p.swans && p.swanPct>SW_MaxSwanPct(A)+0.05)
     {
      string w=StringFormat("Black swans capped at %.0f%% (shocks need spacing).",SW_MaxSwanPct(A));
      r.warning=(r.warning=="" ? w : r.warning+" "+w);
     }
   if(p.regimes && p.regimeLenPct>0 && (int)MathRound(100.0/p.regimeLenPct)>r.regimes)
     {
      string w=StringFormat("Regimes kept to %d bars minimum (%.1f%% each).",SW_MIN_REGIME_BARS,r.regimeLenActual);
      r.warning=(r.warning=="" ? w : r.warning+" "+w);
     }
   long cid=SW_FindOrOpenChart(p.customSymbol,p.timeframe);
   if(cid>0)
     {
      if(p.drawMarkers)
         SW_DrawMarkers(cid,events);
      else
         ObjectsDeleteAll(cid,SW_OBJ_PREFIX);
      ChartSetInteger(cid,CHART_AUTOSCROLL,false);
      ChartNavigate(cid,CHART_END,0);
     }

   r.ok=true;
   r.message=StringFormat("SINGLE WORLD BUILT: %s (%d %s bars from %s) as %d continuous M1 bars + %d real-history warm-up M1 bars",
                          p.customSymbol,nb,EnumToString(p.timeframe),p.sourceSymbol,nm1,nWarm);
   SW_SaveState(r);
   Print(r.message);
   PrintFormat("SingleWorld: seed %I64u | %d regimes, %d black swans, %d secondary | price %.2f-%.2f | world %s to %s",
               r.seed,r.regimes,r.swans,r.secondary,r.priceLow,r.priceHigh,
               TimeToString(r.worldFrom,TIME_DATE),TimeToString(r.worldTo,TIME_DATE));
#ifdef SW_VERBOSE
//--- one line per event: hundreds of lines at high black-swan settings, so only on request
   for(int i=0;i<ArraySize(events);i++)
      PrintFormat("  [%s] bar %d %s %s %s x%.2f (to bar %d)",events[i].eventType,events[i].barIndex,
                  TimeToString(events[i].time,TIME_DATE|TIME_MINUTES),events[i].regimeLabel,events[i].detail,
                  events[i].intensity,events[i].endBarIndex);
#endif
   return(true);
  }

#endif // SINGLEWORLD_BUILD_MQH
//+------------------------------------------------------------------+
