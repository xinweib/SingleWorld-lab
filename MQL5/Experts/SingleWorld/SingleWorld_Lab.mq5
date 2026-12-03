//+------------------------------------------------------------------+
//|                                              SingleWorld_Lab.mq5 |
//|  ONE tool for the whole SingleWorld workflow, as a dashboard:    |
//|    1 BUILD WORLD  - synthetic world as a custom symbol           |
//|    2 RUN THE TEST - exact Strategy Tester settings to use        |
//|    3 ANALYZE      - loads ReportTester-<login>.xlsx and shows the |
//|                     regime / black swan verdict on screen        |
//|                                                                  |
//|  Attach it to a chart of the REAL symbol + timeframe you want to |
//|  stress (e.g. XAUUSD M15). It never places trades.               |
//+------------------------------------------------------------------+
#define SW_NO_INPUTS
#include <SingleWorld\SingleWorldLabDialog.mqh>   // first: it defines SW_LAB_VERSION used below

#property copyright   "Copyright 2026, xinweib"
#property link        "https://github.com/xinweib/SingleWorld-lab"
#property version     SW_LAB_VERSION
#property description "Builds a synthetic stress-test market (regime changes + black swans) as a custom symbol,"
#property description "lists the exact Strategy Tester settings and turns the tester report into a decision report."
#property description "Never opens trades. Uses no DLLs."

input group "=== World (defaults for the dashboard fields) ==="
input string               InpCustomSymbol     = "";                   // Custom symbol name (blank = <chart symbol>_SYN)
input ulong                InpRandomSeed       = 0;                    // Random seed (0 = random)
input int                  InpLookbackBars     = 10000;                // Historical bars used to build the world
input ENUM_SW_PERTURBATION InpPerturbationMode = MODE_BLOCK_BOOTSTRAP; // Perturbation mode
input int                  InpBlockSize        = 10;                   // Block size (block bootstrap)
input int                  InpWarmupDays       = 365;                  // Real history placed before the world (days)

input group "=== Regime Changes ==="
input bool                 InpEnableRegimeChanges = true;              // Inject regime changes
input double               InpRegimeLengthPct     = 33.0;              // Regime length, % of the world (33 = 3 regimes, 10 = 10)
input double               InpRegimeVolMult       = 1.8;               // Volatility multiplier for regime shifts
input double               InpRegimeDriftShift    = 0.5;               // Trend strength (total move ~ shift x 4 x segment volatility)

input group "=== Black Swan Events ==="
input bool                 InpEnableBlackSwan   = true;                // Inject black swan shocks
input double               InpSwanShockPct      = 2.0;                 // Black swans: % of the period inside shock windows (max ~34)
input double               InpSwanShockMult     = 4.0;                 // Shock size (x average bar range)
input double               InpSwanSpikeProb     = 0.03;                // Per-bar chance of a secondary spike/gap in the aftermath
input int                  InpSwanAftermathBars = 5;                   // Aftermath window after each shock (bars)

input group "=== Diagnostics ==="
input bool                 InpDrawChartMarkers  = true;                // Draw regime / swan markers on the world chart
input double               InpOutsizedHitMult   = 2.5;                 // Outsized hit = loss > X * average losing trade
input int                  InpTargetShockHits   = 10;                  // Coverage target: shocks that should catch the EA in a position
input double               InpExtraCostPoints   = 0;                   // Extra cost per trade, points (0 = one typical spread)
input bool                 InpCloneRealData     = false;               // DIAGNOSTIC: build a copy of the REAL data instead

input group "=== Benchmarks (also switchable on the Analyze tab) ==="
input ENUM_SW_RISK_PROFILE InpRiskProfile       = SW_RISK_STANDARD;    // Risk profile
input ENUM_SW_EDGE_PROFILE InpEdgeProfile       = SW_EDGE_STANDARD;    // Edge profile

input group "=== Custom risk benchmarks (used when Risk profile = Custom) ==="
input double               InpCustMaxLossPct    = 2.0;                 // Max loss per trade, % of deposit
input double               InpCustMaxDrawdownPct= 20.0;                // Max drawdown, % (closed and floating)
input double               InpCustMaxWorstPct   = 5.0;                 // Max worst single trade, % of deposit
input double               InpCustMaxOpenRiskPct= 6.0;                 // Max open risk (all open positions hit their stop), %

input group "=== Custom edge benchmarks (used when Edge profile = Custom) ==="
input int                  InpCustMinTrades     = 30;                  // Min trades
input double               InpCustMinProfitFactor=1.20;                // Min profit factor
input double               InpCustMinExpectancyR= 0.10;                // Min expectancy per trade (R)
input double               InpCustMaxShockDamage= 50.0;                // Max % of outside-shock profit shocks may erase
input int                  InpCustMinShockHits  = 5;                   // Min shocks that must catch the EA

CLabDialog g_lab;
//--- In the Strategy Tester (incl. optimization and visual mode) the Lab starts and does NOTHING: no dialog, timer,
//    symbols, charts or files. It must still return INIT_SUCCEEDED, because the MQL5 Market validator runs every
//    product in the tester and fails it on a non-zero OnInit ("tester stopped because OnInit returns non-zero code").
bool       g_inTester=false;     // live-chart behaviour is unchanged: every guard below tests only this flag

//+------------------------------------------------------------------+
int OnInit()
  {
   g_inTester=(MQLInfoInteger(MQL_TESTER) || MQLInfoInteger(MQL_OPTIMIZATION) || MQLInfoInteger(MQL_VISUAL_MODE));
   if(g_inTester)
     {
      Print("SingleWorld Lab is a dashboard for a live chart. Run your EA in the tester, not the Lab.");
      return(INIT_SUCCEEDED);   // nothing is created; every handler below is a no-op
     }
   SWBuildParams p;
   p.sourceSymbol     =_Symbol;
   p.timeframe        =(ENUM_TIMEFRAMES)_Period;
   p.customSymbol     =(InpCustomSymbol=="" ? _Symbol+"_SYN" : InpCustomSymbol);
   p.lookbackBars     =InpLookbackBars;
   p.seed             =InpRandomSeed;
   p.mode             =InpPerturbationMode;
   p.blockSize        =InpBlockSize;
   p.warmupDays       =InpWarmupDays;
   p.regimes          =InpEnableRegimeChanges;
   p.regimeLenPct     =InpRegimeLengthPct;
   p.regimeVolMult    =InpRegimeVolMult;
   p.regimeDriftShift =InpRegimeDriftShift;
   p.swans            =InpEnableBlackSwan;
   p.swanPct          =InpSwanShockPct;
   p.swanMult         =InpSwanShockMult;
   p.swanSpikeProb    =InpSwanSpikeProb;
   p.swanAftermath    =InpSwanAftermathBars;
   p.drawMarkers      =InpDrawChartMarkers;
   p.cloneRealData    =InpCloneRealData;
   SWLimits custom;
   custom.risk    =InpCustMaxLossPct;
   custom.dd      =InpCustMaxDrawdownPct;
   custom.worst   =InpCustMaxWorstPct;
   custom.open    =InpCustMaxOpenRiskPct;
   custom.trades  =InpCustMinTrades;
   custom.pf      =InpCustMinProfitFactor;
   custom.expR    =InpCustMinExpectancyR;
   custom.shock   =InpCustMaxShockDamage;
   custom.hits    =InpCustMinShockHits;
   custom.riskName="Custom";
   custom.edgeName="Custom";
   g_lab.Setup(p,InpOutsizedHitMult,InpTargetShockHits,InpRiskProfile,InpEdgeProfile,custom,InpExtraCostPoints);
   if(!g_lab.Create(0,"SingleWorld Lab",0,20,20,20+LAB_W,20+LAB_H))
     {
      Print("SingleWorld Lab: could not create the dashboard");
      return(INIT_FAILED);
     }
   g_lab.Caption("SingleWorld Lab v"+SW_LAB_VERSION);   // the dialog NAME stays: it prefixes every object
   g_lab.Run();
   g_lab.ShowPage(0);
   EventSetTimer(1);
   return(INIT_SUCCEEDED);
  }

//+------------------------------------------------------------------+
void OnDeinit(const int reason)
  {
   if(g_inTester)
      return;              // nothing was created in the tester: nothing to close or destroy
   EventKillTimer();
   g_lab.CloseReport();   // the report image can't outlive the EA, so don't leave its blank window behind
   g_lab.Destroy(reason);
  }

//+------------------------------------------------------------------+
void OnTimer()
  {
   if(g_inTester)
      return;
   g_lab.OnTimerTick();
  }

//+------------------------------------------------------------------+
void OnTick()
  {
//--- the Lab never trades; deliberately empty in the tester and on a live chart
  }

//+------------------------------------------------------------------+
void OnChartEvent(const int id,const long &lparam,const double &dparam,const string &sparam)
  {
   if(g_inTester)
      return;
   g_lab.ChartEvent(id,lparam,dparam,sparam);
  }
//+------------------------------------------------------------------+
