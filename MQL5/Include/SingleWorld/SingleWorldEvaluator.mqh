//+------------------------------------------------------------------+
//|                                        SingleWorldEvaluator.mqh  |
//|  Stress Window Performance Evaluator.                            |
//|                                                                  |
//|  Maps the EA's closed (and still open) positions on the custom   |
//|  symbol to the Regime-Change and Black-Swan windows recorded in  |
//|  SingleWorld_Events.csv, diagnoses black swan loss drivers       |
//|  (big single hits / stacked positions / consecutive losses) and  |
//|  writes a plain-English verdict to the Experts log, the chart    |
//|  Comment() and MQL5/Files/SingleWorld_Verdict.txt.               |
//|                                                                  |
//|  Two ways to feed it trades:                                     |
//|   a) EA as .ex5 only (paid Market EAs): run it in the tester,    |
//|      save the report, press ANALYZE in SingleWorld_Lab, which    |
//|      calls SingleWorld_EvaluateTrades() with rebuilt positions.  |
//|   b) EA source available: #include this file in the EA and call  |
//|      SingleWorld_OnInit() / SingleWorld_OnDeinit(reason).        |
//|                                                                  |
//|  Define SW_NO_INPUTS before the include to suppress the inputs   |
//|  (and the OnInit/OnDeinit hooks).                                |
//+------------------------------------------------------------------+
#ifndef SINGLEWORLD_EVALUATOR_MQH
#define SINGLEWORLD_EVALUATOR_MQH

#include "SingleWorldCommon.mqh"

#ifndef SW_NO_INPUTS
input group "=== SingleWorld Stress Diagnostics ==="
input string InpCustomSymbol     = "";                 // Symbol to evaluate (blank = the symbol being tested)
input long   InpTargetMagic      = 0;                  // Magic filter (0 = all trades on the symbol)
input double InpOutsizedHitMult  = 2.5;                // Outsized hit = loss > X * average losing trade
input bool   InpDrawChartMarkers = true;               // Draw regime / swan markers on the chart
#endif

#define SW_SHARE_FLAG     0.40   // a driver must explain >= 40% of the black swan loss to be flagged
#define SW_RISK_PCT_FLAG  5.0    // a single swan hit > 5% of the balance = oversized risk per trade
#define SW_MIN_REGIME_TRADES 10  // fewer trades than this in a regime = too few to judge it
#define SW_MIN_SWAN_HITS      5  // exposed to fewer shocks than this = tail risk barely tested

//--- DECISION RULES (section 5). Fixed limits: every number in the report is shown next to one of these.
//    RISK  (changes with lot size): checked as tested, then with every trade rescaled to 2% and 1% risk
#define SW_LIM_RISK        2.0   // typical loss per trade, % of balance at entry  (max)
#define SW_LIM_DD         20.0   // closed and floating drawdown, % of the peak     (max)
#define SW_LIM_WORST       5.0   // worst single trade, % of balance at entry       (max)
#define SW_LIM_OPEN        6.0   // every open position hits its entry stop, %      (max)
//    EDGE  (lot size can't change it)
#define SW_LIM_TRADES       30   // trades needed before anything is judged         (min)
#define SW_LIM_PF         1.20   // profit factor                                    (min)
#define SW_LIM_EXPR       0.10   // expectancy per trade in R (R = typical loss)    (min)
#define SW_LIM_SHOCK      50.0   // shocks may erase at most this % of the profit made outside them
//    VERDICTS: edge fails -> NO EDGE (even if risk also fails); edge + risk pass as tested -> ROBUST;
//              edge passes, risk fails as tested -> RISK TOO HIGH (WHY line 1 says whether it passes rescaled)
#define SW_EDGE_ROWS          6  // trades, PF, win rate, avg win/avg loss, expectancy, shock damage
#define SW_RISK_ROWS          5  // typical loss, closed DD, worst trade, open risk, floating DD
#define SW_SL_NONE         -1.0  // SWTrade.slDist: the entry order had no stop loss
#define SW_SL_UNKNOWN      -2.0  // SWTrade.slDist: the source has no stop data for this trade
#define SW_FLOAT_RATIO      1.5  // floating DD this many times the closed DD (and 1+ point above it) gets a WHY line

//--- BENCHMARK PROFILES. The SW_LIM_* values above are the Standard presets; the user picks a profile per side,
//    or Custom with their own numbers. Applied at analysis time, so changing a profile needs no re-test.
enum ENUM_SW_RISK_PROFILE
  {
   SW_RISK_CONSERVATIVE = 0,  // Conservative (1% loss, 10% drawdown)
   SW_RISK_STANDARD     = 1,  // Standard (2% loss, 20% drawdown)
   SW_RISK_AGGRESSIVE   = 2,  // Aggressive (3% loss, 35% drawdown)
   SW_RISK_CUSTOM       = 3   // Custom (EA inputs)
  };
enum ENUM_SW_EDGE_PROFILE
  {
   SW_EDGE_STRICT       = 0,  // Strict (PF 1.40, 50 trades)
   SW_EDGE_STANDARD     = 1,  // Standard (PF 1.20, 30 trades)
   SW_EDGE_LENIENT      = 2,  // Lenient (PF 1.05, 20 trades)
   SW_EDGE_CUSTOM       = 3   // Custom (EA inputs)
  };

struct SWLimits
  {
   //--- risk (max, % of the balance when each trade opened)
   double            risk;      // typical loss per trade
   double            dd;        // max drawdown
   double            worst;     // worst single trade
   double            open;      // loss if every open position hit its entry stop at once
   //--- edge
   int               trades;    // min trades
   double            pf;        // min profit factor
   double            expR;      // min expectancy (R)
   double            shock;     // max % of outside-shock profit that shocks may erase
   int               hits;      // min shock hits before shock damage counts as tested
   string            riskName;  // shown on the report so a reader knows which limits were used
   string            edgeName;
  };

//--- risk + edge presets; `custom` supplies the numbers for a Custom side
void SW_MakeLimits(const ENUM_SW_RISK_PROFILE rp,const ENUM_SW_EDGE_PROFILE ep,const SWLimits &custom,SWLimits &l)
  {
   switch(rp)
     {
      case SW_RISK_CONSERVATIVE:
         l.risk=1.0; l.dd=10.0; l.worst=3.0; l.open=3.0; l.riskName="Conservative"; break;
      case SW_RISK_AGGRESSIVE:
         l.risk=3.0; l.dd=35.0; l.worst=8.0; l.open=10.0; l.riskName="Aggressive"; break;
      case SW_RISK_CUSTOM:
         l.risk=custom.risk; l.dd=custom.dd; l.worst=custom.worst; l.open=custom.open; l.riskName="Custom"; break;
      default:
         l.risk=SW_LIM_RISK; l.dd=SW_LIM_DD; l.worst=SW_LIM_WORST; l.open=SW_LIM_OPEN; l.riskName="Standard"; break;
     }
   switch(ep)
     {
      case SW_EDGE_STRICT:
         l.trades=50; l.pf=1.40; l.expR=0.20; l.shock=30.0; l.hits=10; l.edgeName="Strict"; break;
      case SW_EDGE_LENIENT:
         l.trades=20; l.pf=1.05; l.expR=0.02; l.shock=80.0; l.hits=3; l.edgeName="Lenient"; break;
      case SW_EDGE_CUSTOM:
         l.trades=custom.trades; l.pf=custom.pf; l.expR=custom.expR; l.shock=custom.shock; l.hits=custom.hits;
         l.edgeName="Custom"; break;
      default:
         l.trades=SW_LIM_TRADES; l.pf=SW_LIM_PF; l.expR=SW_LIM_EXPR; l.shock=SW_LIM_SHOCK; l.hits=SW_MIN_SWAN_HITS;
         l.edgeName="Standard"; break;
     }
//--- keep custom numbers usable (a 0 limit would make every check meaningless or divide by zero)
   l.risk  =MathMax(l.risk,0.1);
   l.dd    =MathMax(l.dd,0.1);
   l.worst =MathMax(l.worst,0.1);
   l.open  =MathMax(l.open,0.1);
   l.trades=MathMax(l.trades,1);
   l.pf    =MathMax(l.pf,0.01);
   l.shock =MathMax(l.shock,0.0);
   l.hits  =MathMax(l.hits,1);
  }

//--- what the caller knows beyond the trade list: MT5's own equity drawdown, and what a price move and a spread cost
struct SWExtras
  {
   double            eqDD;           // max floating (equity) drawdown in %, from the tester report; < 0 = unknown
   double            valuePerPrice;  // money per 1.0 of price move per 1.0 lot; 0 = unknown
   double            spread;         // typical spread of the tested world, in price; 0 = unknown
   double            fixedPoints;    // user's fixed extra cost per trade in points; 0 = use one typical spread
   double            point;          // symbol point; 0 = unknown
   int               digits;         // symbol digits
  };
void SW_ExtrasReset(SWExtras &x)
  {
   x.eqDD=-1.0;
   x.valuePerPrice=0.0;
   x.spread=0.0;
   x.fixedPoints=0.0;
   x.point=0.0;
   x.digits=5;
  }

#define SW_V_ROBUST "ROBUST"         // edge and risk pass as tested
#define SW_V_RISK   "RISK TOO HIGH"  // edge passes, risk fails as tested (passes rescaled, or not: see WHY line 1)
#define SW_V_NOEDGE "NO EDGE"        // edge fails or isn't proven; wins over a risk failure

//--- one EA position (all deals sharing a DEAL_POSITION_ID)
struct SWTrade
  {
   ulong             posId;
   datetime          openTime;
   datetime          closeTime;
   bool              isOpen;
   int               dir;        // +1 buy, -1 sell
   double            volume;
   double            pnl;        // profit + swap + commission + fee
   int               seg;        // regime segment index (by entry time) or -1
   int               ep;         // black swan episode index (exposed during window) or -1
   bool              stacked;    // overlapped another position inside a swan window
   double            balOpen;    // closed balance when the position opened (set by the evaluator)
   double            slDist;     // entry price to the entry order's stop, in price; or SW_SL_NONE / SW_SL_UNKNOWN
  };

struct SWStats
  {
   int               trades;
   int               wins;
   int               losses;
   double            net;
   double            grossLoss;  // positive number
   double            worst;      // most negative pnl
  };

//+------------------------------------------------------------------+
void   SW_StatsReset(SWStats &s)                { s.trades=0; s.wins=0; s.losses=0; s.net=0; s.grossLoss=0; s.worst=0; }
double SW_WinRate(const SWStats &s)             { return(s.trades>0 ? 100.0*s.wins/s.trades : 0.0); }
//--- money with thousands separators: +1,303,575.21 / -847.40
string SW_Money(const double v)
  {
   string digits=DoubleToString(MathAbs(v),2);         // "1303575.21"
   int    dot=StringFind(digits,".");
   string whole=(dot>=0 ? StringSubstr(digits,0,dot) : digits);
   string frac =(dot>=0 ? StringSubstr(digits,dot) : "");
   string out="";
   int    len=StringLen(whole);
   for(int i=0;i<len;i++)
     {
      if(i>0 && (len-i)%3==0)
         out+=",";
      out+=StringSubstr(whole,i,1);
     }
   string sign=(v>=0 ? "+" : "-");
   return(sign+out+frac);
  }

string SW_Num(const double v) { string m=SW_Money(v); return(StringSubstr(m,1)); }   // 1,303,575.21 (no sign)

//--- WHY ordering helpers: severity = how far past the benchmark, in the bad direction
#define SW_SEV_WORST 1.0e9
double SW_SevMax(const double value,const double limit)   // "max" benchmark: value / limit
  {
   if(limit<=0)
      return(value>0 ? SW_SEV_WORST : 1.0);
   return(value/limit);
  }
double SW_SevMin(const double value,const double limit)   // "min" benchmark: limit / value; value <= 0 = worst
  {
   if(value<=0)
      return(SW_SEV_WORST);
   if(limit<=0)
      return(1.0);
   return(limit/value);
  }
int SW_AddReason(string &txt[],int &grp[],double &sev[],const string t,const int g,const double v)
  {
   int k=ArraySize(txt);
   ArrayResize(txt,k+1);
   ArrayResize(grp,k+1);
   ArrayResize(sev,k+1);
   txt[k]=t;
   grp[k]=g;
   sev[k]=v;
   return(k+1);
  }
//--- the WHY heading follows the verdict
string SW_WhyHeading(const string decision)
  {
   if(decision==SW_V_ROBUST)
      return("WHAT STOOD OUT");
   if(decision==SW_V_RISK)
      return("WHERE THE RISK COMES FROM");
   if(decision==SW_V_NOEDGE)
      return("WHERE THE EDGE FALLS SHORT");
   return("WHY");
  }

//--- "wins to cover 1 loss" = average wins needed to earn back one average loss (avg loss / avg win; lower is better)
string SW_WinsToCover(const double ratio)
  {
   if(ratio>=98.0)
      return("0.00");          // no losses
   if(ratio<=0)
      return("no wins");
   return(DoubleToString(1.0/ratio,2));
  }
string SW_Pct(const double v)                   { return(DoubleToString(v,1)+"%"); }
//--- % of balance: 1 decimal, 2 below 1%, "<0.01%" when tiny, so a small real loss never reads as 0.0%
string SW_BalPct(const double v)
  {
   double a=MathAbs(v);
   if(a>0 && a<0.005)
      return("<0.01%");
   return(DoubleToString(v,(a>0 && a<1.0 ? 2 : 1))+"%");
  }
//--- one risk-table value as text: open risk (row 3) has no number when trades were opened without a stop
string SW_RiskText(const int row,const double v,const int noStop)
  {
   if(row==3 && noStop>0)
      return(StringFormat("unlimited, %d %s no stop loss",noStop,(noStop==1 ? "trade had" : "trades had")));
   return(SW_BalPct(v));
  }
void   SW_StatsAdd(SWStats &s,const double p)
  {
   s.trades++;
   s.net+=p;
   if(p>0)
      s.wins++;
   else
      if(p<0)
        {
         s.losses++;
         s.grossLoss+=-p;
         if(p<s.worst)
            s.worst=p;
        }
  }

//+------------------------------------------------------------------+
void SW_InitTrade(SWTrade &t,const ulong id)
  {
   t.posId=id;
   t.openTime=0;
   t.closeTime=0;
   t.isOpen=false;
   t.dir=0;
   t.volume=0;
   t.pnl=0;
   t.seg=-1;
   t.ep=-1;
   t.stacked=false;
   t.balOpen=0;
   t.slDist=SW_SL_UNKNOWN;
  }

//+------------------------------------------------------------------+
int SW_FindTrade(const SWTrade &tr[],const ulong id)
  {
   for(int i=ArraySize(tr)-1;i>=0;i--)   // backwards: the match is almost always recent
      if(tr[i].posId==id)
         return(i);
   return(-1);
  }

//+------------------------------------------------------------------+
//| Trades from the account / tester history (EA source available)   |
//+------------------------------------------------------------------+
void SW_CollectTradesFromHistory(const string symbol,const long magic,SWTrade &tr[],double &deposit)
  {
   ArrayResize(tr,0);
   deposit=0.0;
   datetime now=TimeCurrent();
   if(!HistorySelect(0,now+86400))
      Print("SingleWorld: HistorySelect failed, error ",GetLastError());
   int total=HistoryDealsTotal();
   for(int i=0;i<total;i++)
     {
      ulong tk=HistoryDealGetTicket(i);
      if(tk==0)
         continue;
      ENUM_DEAL_TYPE type=(ENUM_DEAL_TYPE)HistoryDealGetInteger(tk,DEAL_TYPE);
      if(type==DEAL_TYPE_BALANCE)
        {
         deposit+=HistoryDealGetDouble(tk,DEAL_PROFIT);
         continue;
        }
      if(type!=DEAL_TYPE_BUY && type!=DEAL_TYPE_SELL)
         continue;
      if(HistoryDealGetString(tk,DEAL_SYMBOL)!=symbol)
         continue;
      if(magic!=0 && HistoryDealGetInteger(tk,DEAL_MAGIC)!=magic)
         continue;
      ulong    pid  =(ulong)HistoryDealGetInteger(tk,DEAL_POSITION_ID);
      datetime tm   =(datetime)HistoryDealGetInteger(tk,DEAL_TIME);
      ENUM_DEAL_ENTRY entry=(ENUM_DEAL_ENTRY)HistoryDealGetInteger(tk,DEAL_ENTRY);
      double   money=HistoryDealGetDouble(tk,DEAL_PROFIT)+HistoryDealGetDouble(tk,DEAL_SWAP)+
                     HistoryDealGetDouble(tk,DEAL_COMMISSION)+HistoryDealGetDouble(tk,DEAL_FEE);
      int k=SW_FindTrade(tr,pid);
      if(k<0)
        {
         k=ArraySize(tr);
         ArrayResize(tr,k+1);
         SW_InitTrade(tr[k],pid);
        }
      tr[k].pnl+=money;
      if(entry==DEAL_ENTRY_IN)
        {
         if(tr[k].openTime==0 || tm<tr[k].openTime)
            tr[k].openTime=tm;
         if(tr[k].dir==0)
            tr[k].dir=(type==DEAL_TYPE_BUY ? 1 : -1);
         tr[k].volume+=HistoryDealGetDouble(tk,DEAL_VOLUME);
        }
      else
         if(tm>tr[k].closeTime)
            tr[k].closeTime=tm;
     }
//--- positions still open: add floating PnL
   for(int i=PositionsTotal()-1;i>=0;i--)
     {
      ulong tk=PositionGetTicket(i);
      if(tk==0 || PositionGetString(POSITION_SYMBOL)!=symbol)
         continue;
      if(magic!=0 && PositionGetInteger(POSITION_MAGIC)!=magic)
         continue;
      ulong pid=(ulong)PositionGetInteger(POSITION_IDENTIFIER);
      int k=SW_FindTrade(tr,pid);
      if(k<0)
        {
         k=ArraySize(tr);
         ArrayResize(tr,k+1);
         SW_InitTrade(tr[k],pid);
         tr[k].openTime=(datetime)PositionGetInteger(POSITION_TIME);
         tr[k].dir=((ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE)==POSITION_TYPE_BUY ? 1 : -1);
         tr[k].volume=PositionGetDouble(POSITION_VOLUME);
        }
      tr[k].isOpen=true;
      tr[k].closeTime=now;
      tr[k].pnl+=PositionGetDouble(POSITION_PROFIT)+PositionGetDouble(POSITION_SWAP);
     }
   if(deposit<=0)
     {
      double sum=0;
      for(int k=0;k<ArraySize(tr);k++)
         sum+=tr[k].pnl;
      deposit=AccountInfoDouble(ACCOUNT_BALANCE)-sum;
     }
  }

//+------------------------------------------------------------------+
//| Structured verdict for dashboards (the text report stays the     |
//| source of truth; this mirrors it field by field)                 |
//+------------------------------------------------------------------+
struct SWRegimeRow
  {
   string            label;
   datetime          t0;
   datetime          t1;
   int               bar0;
   int               bar1;
   int               trades;
   double            net;
   double            winRate;
   double            worst;
  };

struct SWSwanRow
  {
   int               episode;
   datetime          time;
   string            detail;
   double            intensity;
   int               exposed;
   double            net;
   int               maxConc;
   double            lots;
  };

class CSWVerdict
  {
public:
   bool              valid;
   string            symbol;
   string            source;
   string            error;
   int               trades;
   double            net;
   double            netPct;
   double            winRate;
   double            worst;
   double            deposit;
   SWRegimeRow       regimes[];
   string            regimeState;      // UNTESTED / ROBUST / REGIME-DEPENDENT / FAILS IN ALL REGIMES / NOT INJECTED
   string            regimeVerdict;
   string            transitionNote;
   SWSwanRow         swans[];
   int               swanTrades;
   double            swanNet;
   double            swanWorst;
   bool              swanExposed;
   bool              flagBig,flagStack,flagStreak,flagRisk;
   string            bigText,stackText,streakText;
   string            primary;
   string            swanVerdict;
   string            context;
   string            takeaway;
   string            takeawayHead;     // KEEP / KEEP (PROVISIONAL) / KEEP & TUNE / ... / RETHINK
   string            warnings[];
   //--- chart data
   datetime          worldFrom;
   datetime          worldTo;
   int               worldBars;
   datetime          tClose[];         // trade close times, ascending
   double            tPnl[];           // matching trade PnL
   datetime          bandT0[];         // every regime segment, for shading the P&L chart
   datetime          bandT1[];
   string            bandLabel[];
   //--- stress coverage
   int               swanHits;         // shocks with at least one exposed position
   int               swanTotal;
   bool              swanLimited;      // fewer than SW_MIN_SWAN_HITS hits
   double            inMarketPct;      // % of the world the EA held a position
   double            pHit;             // estimated chance that one shock hits a position
   int               targetHits;
   int               recSwans;         // black swans needed for targetHits (0 = no advice)
   double            recSwanPct;       // the same, as % of the stress period under shock
   bool              recCapped;        // world too short for that many shocks
   int               recLookback;      // lookback so every regime gets enough trades (0 = fine)
   string            expert;           // EA name (filled by the caller from the report)
   //--- DECISION (section 5): the only verdict; banner, text and report all read these
   string            decision;         // SW_V_ROBUST / SW_V_RISK / SW_V_NOEDGE
   string            decisionWhy;      // one sentence from the rule that fired
   SWLimits          lim;              // the benchmarks this verdict was judged against (profile names included)
   bool              edgePass;
   bool              riskPass;         // at the tested size
   //--- risk table: rows 0 typical loss %, 1 closed max DD %, 2 worst trade %, 3 open risk %, 4 floating max DD %;
   //    columns 0 as tested, 1 rescaled to 2% risk, 2 rescaled to 1% risk
   double            rk[SW_RISK_ROWS][3];
   bool              rkPass[SW_RISK_ROWS][3];
   bool              eqKnown;          // the report had a floating drawdown (if not, row 4 is 0 and was not judged)
   bool              slKnown;          // the report had stop losses (if not, row 3 is 0 and was not judged)
   int               noStop;           // trades opened without a stop loss: open risk has no limit, so it fails
   int               lossStreak;       // most losing trades in a row (information only, no benchmark)
   //--- extra-cost (spread/slippage) line: an estimate, never part of the verdict
   string            frName;
   string            frValue;
   string            frLimit;
   int               frState;          // 1 edge survives, 0 edge gone, -1 not measurable
   bool              riskPassAt[3];
   double            lotAt[3];         // typical lot at each sizing
   double            depNeeded[3];     // deposit needed when that lot is below the minimum lot
   bool              tradableAt[3];    // lot rounded down to the volume step is still >= min lot
   string            riskBadge;        // PASS / FAIL AS TESTED - PASSES RESCALED / ...ONLY WITH DEPOSIT >= X / FAIL
   int               riskBadgeState;   // 0 pass, 1 fixable now, 2 fixable with more deposit, 3 fail
   double            lotNow;
   double            minLot;
   double            lotStep;
   //--- payoff ratio (lot-size independent): what the edge needs
   double            avgWin;
   double            avgLoss;
   int               nWin;
   double            ratio;            // avg win / avg loss
   double            rStar;            // ratio needed for PF_min at this win rate
   double            tgtLoss;          // avg loss that would reach rStar
   double            tgtWin;           // avg win that would reach rStar
   double            pctCut;
   double            pctRaise;
   string            edgeAction;       // full sentence (text report + EDGE panel)
   string            shockLine;        // "Shocks: N trades caught in shocks. x% closed in profit (...) ... Net ..."
   double            ddPeakBal;
   double            ddTroughBal;
   double            typicalLoss;      // median losing trade (= 1R)
   int               nLoss;
   double            grossLossAll;
   int               maxOpen;          // most positions open at the same time
   //--- edge table: 0 trades, 1 profit factor, 2 win rate vs breakeven, 3 avg win/avg loss, 4 expectancy R, 5 shocks
   string            edName[SW_EDGE_ROWS];
   string            edValue[SW_EDGE_ROWS];
   string            edLimit[SW_EDGE_ROWS];
   int               edState[SW_EDGE_ROWS];  // 1 pass, 0 fail, -1 not tested
   double            pf;
   double            beWinRate;
   double            expR;
   double            shockCost;
   double            outsideNet;
   double            erasePct;
   //--- max drawdown as tested (for the equity chart)
   datetime          ddPeakT;
   datetime          ddTroughT;
   double            ddMoney;
   //--- ordered reasons (biggest money impact first) and the coverage notice
   string            reasons[];
   string            notice;          // coverage notice shown instead of next steps

   void              ResetExtra(void)
     {
      decision="";
      decisionWhy="";
      edgePass=false;
      riskPass=false;
      eqKnown=false;
      slKnown=false;
      noStop=0;
      lossStreak=0;
      frName="";
      frValue="";
      frLimit="";
      frState=-1;
      for(int i=0;i<SW_RISK_ROWS;i++)
         for(int j=0;j<3;j++)
           {
            rk[i][j]=0;
            rkPass[i][j]=false;
           }
      for(int j=0;j<3;j++)
        {
         riskPassAt[j]=false;
         lotAt[j]=0;
         depNeeded[j]=0;
         tradableAt[j]=false;
        }
      riskBadge="";
      riskBadgeState=3;
      lotNow=0;
      minLot=0;
      lotStep=0;
      avgWin=0;
      avgLoss=0;
      nWin=0;
      ratio=0;
      rStar=0;
      tgtLoss=0;
      tgtWin=0;
      pctCut=0;
      pctRaise=0;
      edgeAction="";
      shockLine="";
      ddPeakBal=0;
      ddTroughBal=0;
      typicalLoss=0;
      nLoss=0;
      grossLossAll=0;
      maxOpen=0;
      for(int i=0;i<SW_EDGE_ROWS;i++)
        {
         edName[i]="";
         edValue[i]="";
         edLimit[i]="";
         edState[i]=-1;
        }
      pf=0;
      beWinRate=0;
      expR=0;
      shockCost=0;
      outsideNet=0;
      erasePct=0;
      ddPeakT=0;
      ddTroughT=0;
      ddMoney=0;
      ArrayResize(reasons,0);
      notice="";
      worldFrom=0;
      worldTo=0;
      worldBars=0;
      ArrayResize(tClose,0);
      ArrayResize(tPnl,0);
      ArrayResize(bandT0,0);
      ArrayResize(bandT1,0);
      ArrayResize(bandLabel,0);
      recSwanPct=0;
      swanHits=0;
      swanTotal=0;
      swanLimited=false;
      inMarketPct=0;
      pHit=0;
      recSwans=0;
      recCapped=false;
      recLookback=0;
     }

   void              Reset(void)
     {
      valid=false;
      symbol="";
      source="";
      error="";
      trades=0;
      net=0;
      netPct=0;
      winRate=0;
      worst=0;
      deposit=0;
      ArrayResize(regimes,0);
      regimeState="";
      regimeVerdict="";
      transitionNote="";
      ArrayResize(swans,0);
      swanTrades=0;
      swanNet=0;
      swanWorst=0;
      swanExposed=false;
      flagBig=false;
      flagStack=false;
      flagStreak=false;
      flagRisk=false;
      bigText="";
      stackText="";
      streakText="";
      primary="";
      swanVerdict="";
      context="";
      takeaway="";
      takeawayHead="";
      ArrayResize(warnings,0);
      ResetExtra();
     }
   void              AddWarning(const string w) { int n=ArraySize(warnings); ArrayResize(warnings,n+1); warnings[n]=w; }
  };

//+------------------------------------------------------------------+
class CSingleWorldEvaluator
  {
private:
   CSWVerdict       *m_out;          // optional structured output (not owned)
   SWEvent           m_ev[];
   int               m_seg[];       // indexes of REGIME_CHANGE rows in m_ev
   int               m_epi[];       // indexes of main BLACK_SWAN rows in m_ev
   SWTrade           m_tr[];
   string            m_lines[];
   string            m_symbol;
   string            m_source;
   double            m_mult;
   double            m_deposit;
   int               m_barSec;
   string            m_where;
   //--- results shared between sections
   SWStats           m_all;
   int               m_regimeState;   // -1 n/a, 0 untested, 1 robust, 2 regime-dependent, 3 fails everywhere
   string            m_regimeBrief;
   string            m_regimeHint;
   double            m_swanNet;
   int               m_swanTrades;
   bool              m_swanExposed;
   bool              m_swanControlled;
   bool              m_flagBig,m_flagStack,m_flagStreak,m_flagRisk;
   string            m_primary;
   string            m_swanBrief;
   int               m_swanHits;       // episodes with at least one exposed position
   int               m_swanWins;       // shock-exposed trades closed in profit / in loss, and their totals
   int               m_swanLosses;
   double            m_swanGrossWin;
   double            m_swanGrossLoss;
   int               m_targetHits;     // coverage target for the advice in section 4
   int               m_segTrades[];    // trades per regime type
   string            m_typeName[];     // regime types and their totals (for the decision's reasons)
   int               m_typeTrades[];
   double            m_typeNet[];

   void              Add(const string s) { int n=ArraySize(m_lines); ArrayResize(m_lines,n+1); m_lines[n]=s; }
   void              AssignWindows(void);
   bool              ActiveAt(const int k,const datetime t);
   int               MaxLossStreak(const int &idx[],double &streakLoss);
   void              SectionHeader(void);
   void              SectionRegime(void);
   void              SectionSwan(void);
   string            SectionOverall(void);
   void              SectionCoverage(void);
   string            SectionDecision(void);
   void              ComputeBalances(void);
   double            PnlPct(const int i) const;
   void              SimDrawdown(const int &ord[],const double f,double &ddPct,double &ddMoney,datetime &peakT,datetime &troughT,
                                 double &peakBal,double &troughBal);
   string            m_expert;         // EA name from the report
   SWLimits          m_lim;            // benchmarks (risk + edge profile)
   SWExtras          m_x;              // floating drawdown and cost data (unknown unless SetExtras was called)
   string            PriceText(const double v) { return(DoubleToString(v,m_x.digits)); }
   string            Join(const string &arr[],const string sep);
   bool              HasOut(void) { return(CheckPointer(m_out)!=POINTER_INVALID); }
public:
                     CSingleWorldEvaluator(void) : m_out(NULL),m_swanHits(0),m_targetHits(10)
     {
      SWLimits none;
      SW_MakeLimits(SW_RISK_STANDARD,SW_EDGE_STANDARD,none,m_lim);
      SW_ExtrasReset(m_x);
     }
   void              SetOutput(CSWVerdict *v) { m_out=v; }
   void              SetTargetHits(const int n) { m_targetHits=MathMax(1,n); }
   void              SetExpert(const string name) { m_expert=name; }
   void              SetLimits(const SWLimits &l) { m_lim=l; }
   void              SetExtras(const SWExtras &x) { m_x=x; }
   //--- trades supplied by the caller (tester report parser, history collector, ...)
   bool              EvaluateTrades(const string symbol,const string source,const SWTrade &trades[],
                                    const double deposit,const double mult,string &full,string &brief);
  };

//+------------------------------------------------------------------+
void CSingleWorldEvaluator::AssignWindows(void)
  {
   SW_StatsReset(m_all);
   for(int k=0;k<ArraySize(m_tr);k++)
     {
      SW_StatsAdd(m_all,m_tr[k].pnl);
      //--- regime: the window the position was opened in
      for(int s=0;s<ArraySize(m_seg);s++)
        {
         int e=m_seg[s];
         if(m_tr[k].openTime>=m_ev[e].time && m_tr[k].openTime<m_ev[e].endTime)
           {
            m_tr[k].seg=s;
            break;
           }
        }
      //--- swan: the position was exposed (open) at any point inside the episode window
      for(int p=0;p<ArraySize(m_epi);p++)
        {
         int e=m_epi[p];
         datetime ws=m_ev[e].time,we=m_ev[e].endTime;
         if(m_tr[k].openTime<we && (m_tr[k].closeTime>=ws || m_tr[k].isOpen))
           {
            m_tr[k].ep=p;
            break;
           }
        }
     }
  }

//+------------------------------------------------------------------+
bool CSingleWorldEvaluator::ActiveAt(const int k,const datetime t)
  {
   return(m_tr[k].openTime<=t && (m_tr[k].isOpen || m_tr[k].closeTime>=t));
  }

//+------------------------------------------------------------------+
//| Longest run of losing trades in close-time order                 |
//+------------------------------------------------------------------+
int CSingleWorldEvaluator::MaxLossStreak(const int &idx[],double &streakLoss)
  {
   int n=ArraySize(idx);
   int ord[];
   ArrayResize(ord,n);
   for(int i=0;i<n;i++)
      ord[i]=idx[i];
   for(int i=1;i<n;i++)
     {
      int key=ord[i];
      int j=i-1;
      while(j>=0 && m_tr[ord[j]].closeTime>m_tr[key].closeTime)
        {
         ord[j+1]=ord[j];
         j--;
        }
      ord[j+1]=key;
     }
   int best=0,cur=0;
   double curLoss=0;
   streakLoss=0;
   for(int i=0;i<n;i++)
     {
      double p=m_tr[ord[i]].pnl;
      if(p<0)
        {
         cur++;
         curLoss+=-p;
         if(cur>best || (cur==best && curLoss>streakLoss))
           {
            best=cur;
            streakLoss=curLoss;
           }
        }
      else
        {
         cur=0;
         curLoss=0;
        }
     }
   return(best);
  }

//+------------------------------------------------------------------+
string CSingleWorldEvaluator::Join(const string &arr[],const string sep)
  {
   string out="";
   for(int i=0;i<ArraySize(arr);i++)
      out+=(i>0 ? sep : "")+arr[i];
   return(out);
  }

//+------------------------------------------------------------------+
void CSingleWorldEvaluator::SectionHeader(void)
  {
   Add("==================================================================");
   Add(" SINGLE-WORLD STRESS VERDICT  ("+m_symbol+")   SingleWorld Lab v"+SW_LAB_VERSION);
   Add("==================================================================");
   Add(StringFormat("Events file : %s (%d rows: %d regime windows, %d black swan episodes)",
                    (m_where=="" ? "NOT FOUND" : m_where),ArraySize(m_ev),ArraySize(m_seg),ArraySize(m_epi)));
   Add(StringFormat("Trades      : %d positions | source: %s | deposit ref %.2f",
                    m_all.trades,m_source,m_deposit));
   Add(StringFormat("Overall     : net %s (%s of deposit) | win rate %s | worst trade %s",
                    SW_Money(m_all.net),SW_Pct(100.0*m_all.net/m_deposit),SW_Pct(SW_WinRate(m_all)),SW_Money(m_all.worst)));
  }

//+------------------------------------------------------------------+
void CSingleWorldEvaluator::SectionRegime(void)
  {
   Add("");
   Add("=== 1) REGIME-CHANGE VERDICT ===");
   int k=ArraySize(m_seg);
   m_regimeHint="";
   ArrayResize(m_segTrades,0);
   ArrayResize(m_typeName,0);
   ArrayResize(m_typeTrades,0);
   ArrayResize(m_typeNet,0);
   if(k==0)
     {
      m_regimeState=-1;
      m_regimeBrief="REGIME: not injected in this world";
      Add("Regime changes were not injected into this world, so there is nothing to judge.");
      if(HasOut())
        {
         m_out.regimeState="NOT INJECTED";
         m_out.regimeVerdict="Regime changes were not injected into this world.";
        }
      return;
     }
   SWStats seg[];
   ArrayResize(seg,k);
   for(int s=0;s<k;s++)
      SW_StatsReset(seg[s]);
   SWStats tot,trans;
   SW_StatsReset(tot);
   SW_StatsReset(trans);
   for(int i=0;i<ArraySize(m_tr);i++)
     {
      int s=m_tr[i].seg;
      if(s<0)
         continue;
      SW_StatsAdd(seg[s],m_tr[i].pnl);
      SW_StatsAdd(tot,m_tr[i].pnl);
      if(s>0)
        {
         int e=m_seg[s];
         int zone=MathMax(3,(m_ev[e].endBarIndex-m_ev[e].barIndex+1)/10);
         if(m_tr[i].openTime<m_ev[e].time+zone*m_barSec)
            SW_StatsAdd(trans,m_tr[i].pnl);
        }
     }
//--- per-segment detail only while it stays readable
   if(k<=12)
      for(int s=0;s<k;s++)
        {
         int e=m_seg[s];
         Add(StringFormat("  R%-2d %-20s bars %5d-%5d | trades %3d | net %10s | win %6s | worst %s",
                          s+1,m_ev[e].regimeLabel,m_ev[e].barIndex,m_ev[e].endBarIndex,seg[s].trades,SW_Money(seg[s].net),
                          SW_Pct(SW_WinRate(seg[s])),SW_Money(seg[s].worst)));
        }
   else
      Add(StringFormat("  %d regime segments: per-segment detail omitted, grouped by regime type below.",k));

//--- judge by regime TYPE: the question is "how does it trade in trends / quiet / high-vol markets",
//    and with many segments a per-segment verdict is unreadable
   string tName[];
   SWStats tSt[];
   int    tSegs[],tBars[];
   datetime tFirst[],tLast[];
   for(int s=0;s<k;s++)
     {
      int e=m_seg[s];
      string lab=m_ev[e].regimeLabel;
      int t=-1;
      for(int q=0;q<ArraySize(tName);q++)
         if(tName[q]==lab)
           { t=q; break; }
      if(t<0)
        {
         t=ArraySize(tName);
         ArrayResize(tName,t+1);
         ArrayResize(tSt,t+1);
         ArrayResize(tSegs,t+1);
         ArrayResize(tBars,t+1);
         ArrayResize(tFirst,t+1);
         ArrayResize(tLast,t+1);
         tName[t]=lab;
         SW_StatsReset(tSt[t]);
         tSegs[t]=0;
         tBars[t]=0;
         tFirst[t]=m_ev[e].time;
         tLast[t]=m_ev[e].endTime;
        }
      tSt[t].trades   +=seg[s].trades;
      tSt[t].wins     +=seg[s].wins;
      tSt[t].losses   +=seg[s].losses;
      tSt[t].net      +=seg[s].net;
      tSt[t].grossLoss+=seg[s].grossLoss;
      tSt[t].worst     =MathMin(tSt[t].worst,seg[s].worst);
      tSegs[t]++;
      tBars[t]+=m_ev[e].endBarIndex-m_ev[e].barIndex+1;
      tLast[t]=MathMax(tLast[t],m_ev[e].endTime);
      if(HasOut())
        {
         int nb=ArraySize(m_out.bandLabel);
         ArrayResize(m_out.bandT0,nb+1);
         ArrayResize(m_out.bandT1,nb+1);
         ArrayResize(m_out.bandLabel,nb+1);
         m_out.bandT0[nb]=m_ev[e].time;
         m_out.bandT1[nb]=m_ev[e].endTime;
         m_out.bandLabel[nb]=lab;
        }
     }
   string good[],bad[],idle[];
   int nt=ArraySize(tName);
   ArrayResize(m_segTrades,nt);
   ArrayResize(m_typeName,nt);
   ArrayResize(m_typeTrades,nt);
   ArrayResize(m_typeNet,nt);
   Add("  By regime type:");
   for(int t=0;t<nt;t++)
     {
      m_segTrades[t]=tSt[t].trades;
      m_typeName[t]=tName[t];
      m_typeTrades[t]=tSt[t].trades;
      m_typeNet[t]=tSt[t].net;
      Add(StringFormat("  %-20s %3d segment(s) %6d bars | trades %3d | net %10s | win %6s | worst %s",
                       tName[t],tSegs[t],tBars[t],tSt[t].trades,SW_Money(tSt[t].net),SW_Pct(SW_WinRate(tSt[t])),
                       SW_Money(tSt[t].worst)));
      if(HasOut())
        {
         int nr=ArraySize(m_out.regimes);
         ArrayResize(m_out.regimes,nr+1);
         m_out.regimes[nr].label   =tName[t];
         m_out.regimes[nr].t0      =tFirst[t];
         m_out.regimes[nr].t1      =tLast[t];
         m_out.regimes[nr].bar0    =tSegs[t];      // for types: number of segments
         m_out.regimes[nr].bar1    =tBars[t];      // for types: total bars
         m_out.regimes[nr].trades  =tSt[t].trades;
         m_out.regimes[nr].net     =tSt[t].net;
         m_out.regimes[nr].winRate =SW_WinRate(tSt[t]);
         m_out.regimes[nr].worst   =tSt[t].worst;
        }
      int n;
      if(tSt[t].trades==0)
        { n=ArraySize(idle); ArrayResize(idle,n+1); idle[n]=tName[t]; }
      else
         if(tSt[t].net>0)
           { n=ArraySize(good); ArrayResize(good,n+1); good[n]=tName[t]; }
         else
           { n=ArraySize(bad); ArrayResize(bad,n+1); bad[n]=tName[t]; }
     }
   Add(StringFormat("  TOTAL in regime windows: trades %d | net %s | win rate %s",
                    tot.trades,SW_Money(tot.net),SW_Pct(SW_WinRate(tot))));

   string verdict;
   if(tot.trades==0)
     {
      m_regimeState=0;
      verdict="UNTESTED: the EA never traded inside the regime windows, so how it handles regime shifts is unknown.";
     }
   else
      if(ArraySize(bad)==0)
        {
         m_regimeState=1;
         verdict="HANDLED REGIME SHIFTS WELL: profitable in every regime it traded ("+Join(good,", ")+").";
        }
      else
         if(ArraySize(good)==0)
           {
            m_regimeState=3;
            verdict="FAILED REGIME SHIFTS: lost money in EVERY regime it traded ("+Join(bad,", ")+
                    "). The problem isn't one bad market condition. The edge itself doesn't hold on this world.";
           }
         else
           {
            m_regimeState=2;
            verdict="REGIME-DEPENDENT: makes money in "+Join(good,", ")+" but loses in "+Join(bad,", ")+
                    ". It only works when the market suits it. It needs a regime filter or adaptive sizing, "+
                    "or it will give gains back whenever conditions change.";
            m_regimeHint="Add a regime filter for "+Join(bad,", ");
           }
   if(ArraySize(idle)>0 && tot.trades>0)
      verdict+=" It did not trade at all in "+Join(idle,", ")+".";
//--- a handful of trades can't support a verdict on a regime
   string thin[];
   for(int t=0;t<nt;t++)
      if(tSt[t].trades>0 && tSt[t].trades<SW_MIN_REGIME_TRADES)
        {
         int n=ArraySize(thin);
         ArrayResize(thin,n+1);
         thin[n]=StringFormat("%s (%d trades)",tName[t],tSt[t].trades);
        }
   if(ArraySize(thin)>0 && tot.trades>0)
      verdict+=" CAUTION: too few trades to judge "+Join(thin,", ")+". Treat the result there as luck, not evidence.";
   Add("  VERDICT: "+verdict);

   if(k>1)
     {
      string tline=StringFormat("  Right after the switches (first ~10%% of each new regime): trades %d | net %s",
                                trans.trades,SW_Money(trans.net));
      if(trans.trades>0 && trans.net<0)
         tline+=" -> losses cluster right after the switch, so the EA is slow to adapt to new conditions.";
      else
         if(trans.trades>0)
            tline+=" -> no damage concentrated at the transitions.";
      Add(tline);
      if(HasOut())
         m_out.transitionNote=StringFormat("After switches: %d trades, net %s%s",trans.trades,SW_Money(trans.net),
                                           (trans.trades>0 && trans.net<0 ? " (slow to adapt)" : ""));
     }
   string state[]={"UNTESTED","ROBUST","REGIME-DEPENDENT","FAILS IN ALL REGIMES"};
   if(HasOut())
     {
      m_out.regimeState=state[m_regimeState];
      m_out.regimeVerdict=verdict;
     }
   m_regimeBrief=StringFormat("REGIME: %s | net %s | %d trades | win %s",
                              state[m_regimeState],SW_Money(tot.net),tot.trades,SW_Pct(SW_WinRate(tot)));
  }

//+------------------------------------------------------------------+
void CSingleWorldEvaluator::SectionSwan(void)
  {
   Add("");
   Add("=== 2) BLACK SWAN VERDICT & LOSS CAUSE ===");
   m_swanNet=0;
   m_swanTrades=0;
   m_swanExposed=false;
   m_swanControlled=true;
   m_flagBig=m_flagStack=m_flagStreak=m_flagRisk=false;
   m_primary="";
   m_swanHits=0;
   m_swanWins=0;
   m_swanLosses=0;
   m_swanGrossWin=0;
   m_swanGrossLoss=0;
   int ne=ArraySize(m_epi);
   if(ne==0)
     {
      m_swanBrief="SWAN: not injected in this world";
      Add("Black swan events were not injected into this world, so there is nothing to judge.");
      if(HasOut())
         m_out.swanVerdict="Black swans were not injected into this world.";
      return;
     }
//--- collect swan trades
   int sw[];
   SWStats st;
   SW_StatsReset(st);
   for(int i=0;i<ArraySize(m_tr);i++)
      if(m_tr[i].ep>=0)
        {
         int n=ArraySize(sw);
         ArrayResize(sw,n+1);
         sw[n]=i;
         SW_StatsAdd(st,m_tr[i].pnl);
        }
   m_swanNet=st.net;
   m_swanWins=st.wins;
   m_swanLosses=st.losses;
   m_swanGrossLoss=st.grossLoss;
   m_swanGrossWin=st.net+st.grossLoss;
   m_swanTrades=st.trades;
   m_swanExposed=(st.trades>0);

//--- baseline average loss: losses outside swan windows (fallback: all losses)
   double sumL=0;
   int    cntL=0;
   for(int i=0;i<ArraySize(m_tr);i++)
      if(m_tr[i].ep<0 && m_tr[i].pnl<0)
        { sumL+=-m_tr[i].pnl; cntL++; }
   string baseNote="losses in normal market time";
   if(cntL<3)
     {
      sumL=0;
      cntL=0;
      for(int i=0;i<ArraySize(m_tr);i++)
         if(m_tr[i].pnl<0)
           { sumL+=-m_tr[i].pnl; cntL++; }
      baseNote="all losses (too few in normal market time)";
     }
   double avgLoss=(cntL>0 ? sumL/cntL : 0.0);
   double thr    =m_mult*avgLoss;

//--- per episode: exposure, concurrency, stacking
   int    maxConc=0;
   double lotsAtMax=0;
   bool   sameDirAtMax=false;
   int    shockBarStops=0;
   for(int p=0;p<ne;p++)
     {
      int e=m_epi[p];
      datetime ws=m_ev[e].time,we=m_ev[e].endTime;
      int L[];
      SWStats es;
      SW_StatsReset(es);
      for(int j=0;j<ArraySize(sw);j++)
         if(m_tr[sw[j]].ep==p)
           {
            int n=ArraySize(L);
            ArrayResize(L,n+1);
            L[n]=sw[j];
            SW_StatsAdd(es,m_tr[sw[j]].pnl);
           }
      int    epConc=0;
      double epLots=0;
      bool   epSame=false;
      int    nl=ArraySize(L);
      for(int c=-1;c<nl;c++)
        {
         datetime t=ws;
         if(c>=0)
            t=MathMax(m_tr[L[c]].openTime,ws);
         if(t>=we)
            continue;
         int    cnt=0,dsum=0;
         double lots=0;
         for(int j=0;j<nl;j++)
            if(ActiveAt(L[j],t))
              { cnt++; lots+=m_tr[L[j]].volume; dsum+=m_tr[L[j]].dir; }
         if(cnt>epConc)
           {
            epConc=cnt;
            epLots=lots;
            epSame=(MathAbs(dsum)==cnt);
           }
        }
      //--- mark positions that overlapped each other inside the window
      for(int a=0;a<nl;a++)
         for(int b=a+1;b<nl;b++)
           {
            int ia=L[a],ib=L[b];
            datetime lo=MathMax(MathMax(m_tr[ia].openTime,m_tr[ib].openTime),ws);
            datetime hi=MathMin(MathMin(m_tr[ia].closeTime,m_tr[ib].closeTime),we);
            if(lo<=hi)
              {
               m_tr[ia].stacked=true;
               m_tr[ib].stacked=true;
              }
           }
      //--- losses taken on the shock bar itself (gap/spike straight through the stop)
      for(int j=0;j<nl;j++)
         if(m_tr[L[j]].pnl<0 && !m_tr[L[j]].isOpen &&
            m_tr[L[j]].closeTime>=ws && m_tr[L[j]].closeTime<ws+m_barSec)
            shockBarStops++;
      if(epConc>maxConc)
        {
         maxConc=epConc;
         lotsAtMax=epLots;
         sameDirAtMax=epSame;
        }
      if(es.trades>0)
         m_swanHits++;
      Add(StringFormat("  Swan #%d %s %-15s x%.1f | exposed %d | net %10s | max concurrent %d (%.2f lots)",
                       m_ev[e].episodeId,TimeToString(ws,TIME_DATE|TIME_MINUTES),m_ev[e].detail,m_ev[e].intensity,
                       es.trades,SW_Money(es.net),epConc,epLots));
      if(HasOut())
        {
         int ns=ArraySize(m_out.swans);
         ArrayResize(m_out.swans,ns+1);
         m_out.swans[ns].episode  =m_ev[e].episodeId;
         m_out.swans[ns].time     =ws;
         m_out.swans[ns].detail   =m_ev[e].detail;
         m_out.swans[ns].intensity=m_ev[e].intensity;
         m_out.swans[ns].exposed  =es.trades;
         m_out.swans[ns].net      =es.net;
         m_out.swans[ns].maxConc  =epConc;
         m_out.swans[ns].lots     =epLots;
        }
     }
   if(HasOut())
     {
      m_out.swanTrades=st.trades;
      m_out.swanNet=st.net;
      m_out.swanWorst=st.worst;
      m_out.swanExposed=(st.trades>0);
     }

   Add(StringFormat("  TOTAL in black swan windows: trades %d | net %s | win rate %s | worst hit %s",
                    st.trades,SW_Money(st.net),SW_Pct(SW_WinRate(st)),SW_Money(st.worst)));

   if(st.trades==0)
     {
      m_swanBrief="SWAN: NO EXPOSURE (EA was flat during every shock)";
      Add("  VERDICT: NOT TESTED. The EA was flat during every black swan window, so the shocks never touched it.");
      Add("           Rerun with another seed or a higher black-swan % to actually test tail exposure.");
      if(HasOut())
         m_out.swanVerdict="NOT TESTED: the EA was flat during every shock. Rebuild with more shocks or another seed.";
      return;
     }

//--- 1) big single-trade / single-bar hits
   double gross=st.grossLoss;
   int    outsizedCnt=0;
   double outsizedLoss=0;
   string barKeys[];
   double barLoss[];
   int    barCnt[];
   for(int j=0;j<ArraySize(sw);j++)
     {
      double p=m_tr[sw[j]].pnl;
      if(p>=0)
         continue;
      if(thr>0 && -p>thr)
        { outsizedCnt++; outsizedLoss+=-p; }
      datetime ct=m_tr[sw[j]].closeTime;
      string key=TimeToString(ct-(m_barSec>0 ? ct%m_barSec : 0),TIME_DATE|TIME_MINUTES);
      int f=-1;
      for(int q=0;q<ArraySize(barKeys);q++)
         if(barKeys[q]==key)
           { f=q; break; }
      if(f<0)
        {
         f=ArraySize(barKeys);
         ArrayResize(barKeys,f+1);
         ArrayResize(barLoss,f+1);
         ArrayResize(barCnt,f+1);
         barKeys[f]=key;
         barLoss[f]=0;
         barCnt[f]=0;
        }
      barLoss[f]+=-p;
      barCnt[f]++;
     }
   double worstBar=0;
   int    worstBarCnt=0;
   string worstBarKey="-";
   for(int q=0;q<ArraySize(barKeys);q++)
      if(barLoss[q]>worstBar)
        { worstBar=barLoss[q]; worstBarCnt=barCnt[q]; worstBarKey=barKeys[q]; }
   double worstShare   =(gross>0 ? -st.worst/gross : 0);
   double outsizedShare=(gross>0 ? outsizedLoss/gross : 0);
   double worstBarShare=(gross>0 ? worstBar/gross : 0);
   double bigShare=outsizedShare;
   if(thr>0 && worstBar>thr)
      bigShare=MathMax(bigShare,worstBarShare);
   if(thr>0 && -st.worst>thr)
      bigShare=MathMax(bigShare,worstShare);
   m_flagBig=(gross>0 && bigShare>=SW_SHARE_FLAG && (outsizedCnt>0 || (thr>0 && worstBar>thr)));

//--- 2) stacked positions
   double stackLoss=0;
   int    stackCnt=0;
   for(int j=0;j<ArraySize(sw);j++)
      if(m_tr[sw[j]].stacked)
        {
         stackCnt++;
         if(m_tr[sw[j]].pnl<0)
            stackLoss+=-m_tr[sw[j]].pnl;
        }
   double stackShare=(gross>0 ? stackLoss/gross : 0);
   m_flagStack=(maxConc>=2 && stackShare>=SW_SHARE_FLAG);

//--- 3) consecutive losses
   double streakLoss=0;
   int    streak=MaxLossStreak(sw,streakLoss);
   double streakShare=(gross>0 ? streakLoss/gross : 0);
   m_flagStreak=(streak>=3 && streakShare>=SW_SHARE_FLAG);

//--- risk per trade
   double worstPct=0,swanPctSum=0;     // % of the balance at the time, not of the starting deposit
   for(int q=0;q<ArraySize(sw);q++)
     {
      double pp=PnlPct(sw[q]);
      swanPctSum+=pp;
      if(-pp>worstPct)
         worstPct=-pp;
     }
   m_flagRisk=(worstPct>SW_RISK_PCT_FLAG);

   Add(StringFormat("  Loss drivers (black swan gross loss %.2f, baseline avg loss %.2f from %s, outsized > %.2f):",
                    gross,avgLoss,baseNote,thr));
   Add(StringFormat("   [%s] BIG SINGLE-BAR / SINGLE-TRADE HITS: worst trade %s (%s of swan loss, %s of the balance); "
                    "%d trade(s) > %.1fx avg loss = %s of swan loss; worst bar %s lost %.2f over %d trade(s) (%s); "
                    "%d loss(es) closed ON the shock bar (gap/spike through the stop).",
                    (m_flagBig ? "X" : " "),SW_Money(st.worst),SW_Pct(100*worstShare),SW_Pct(worstPct),
                    outsizedCnt,m_mult,SW_Pct(100*outsizedShare),worstBarKey,worstBar,worstBarCnt,
                    SW_Pct(100*worstBarShare),shockBarStops));
   Add(StringFormat("   [%s] STACKED POSITIONS: max %d concurrent position(s) (%.2f lots%s) inside a swan window; "
                    "%d overlapping position(s) lost %.2f = %s of swan loss.",
                    (m_flagStack ? "X" : " "),maxConc,lotsAtMax,
                    (maxConc>=2 ? (sameDirAtMax ? ", ALL SAME DIRECTION / unhedged" : ", mixed directions") : ""),
                    stackCnt,stackLoss,SW_Pct(100*stackShare)));
   Add(StringFormat("   [%s] CONSECUTIVE LOSSES: longest losing streak in swan windows %d trade(s) = %.2f (%s of swan loss).",
                    (m_flagStreak ? "X" : " "),streak,streakLoss,SW_Pct(100*streakShare)));

//--- primary driver
   double bestShare=-1;
   int    nflags=0;
   string flagged[];
   if(m_flagBig)
     {
      ArrayResize(flagged,++nflags);
      flagged[nflags-1]="Big Single-Bar Hits";
      if(bigShare>bestShare) { bestShare=bigShare; m_primary="Big Single-Bar Hits"; }
     }
   if(m_flagStack)
     {
      ArrayResize(flagged,++nflags);
      flagged[nflags-1]="Stacked Positions";
      if(stackShare>bestShare) { bestShare=stackShare; m_primary="Stacked Positions"; }
     }
   if(m_flagStreak)
     {
      ArrayResize(flagged,++nflags);
      flagged[nflags-1]="Consecutive Losses";
      if(streakShare>bestShare) { bestShare=streakShare; m_primary="Consecutive Losses"; }
     }

   double lossPctDep=MathMax(0.0,-swanPctSum);
   m_swanControlled=(st.net>=0 || (nflags==0 && !m_flagRisk && lossPctDep<=1.0));
   string verdict;
   if(st.net>=0)
      verdict=StringFormat("CONTROLLED: the EA came through the black swans at %s net. The tail shocks did not hurt it.",SW_Money(st.net));
   else
      if(m_swanControlled)
         verdict=StringFormat("MINIMAL / CONTROLLED: black swan loss %s (%s of the account) is small and no single driver dominates.",
                              SW_Money(st.net),SW_Pct(lossPctDep));
      else
         if(nflags==0)
            verdict=StringFormat("DIFFUSE LOSS: black swans cost %s (%s of the account), but it is spread across ordinary trades. "
                                 "No single hit, stack or streak explains it.",SW_Money(st.net),SW_Pct(lossPctDep));
         else
            if(nflags==1)
               verdict=StringFormat("LOSS CAUSED BY %s: black swans cost %s (%s of the account), and %s explains %s of it.",
                                    m_primary,SW_Money(st.net),SW_Pct(lossPctDep),m_primary,SW_Pct(100*bestShare));
            else
               verdict=StringFormat("LOSS CAUSED BY A COMBINATION (%s). Black swans cost %s (%s of the account). "
                                    "The primary driver is %s (%s of the loss).",
                                    Join(flagged," + "),SW_Money(st.net),SW_Pct(lossPctDep),m_primary,SW_Pct(100*bestShare));
   if(m_flagRisk)
      verdict+=StringFormat(" WARNING: one swan hit alone cost %s of the balance, so risk per trade is oversized.",SW_Pct(worstPct));
//--- a handful of exposed shocks can't support "controlled": say how thin the evidence is
   if(m_swanHits<m_lim.hits)
      verdict=StringFormat("LIMITED EVIDENCE (in a position during only %d of %d shocks): ",m_swanHits,ne)+verdict;
   Add("  VERDICT: "+verdict);

   if(HasOut())
     {
      m_out.flagBig=m_flagBig;
      m_out.flagStack=m_flagStack;
      m_out.flagStreak=m_flagStreak;
      m_out.flagRisk=m_flagRisk;
      m_out.bigText=StringFormat("worst %s, %d outsized, worst bar %.2f (%s)",SW_Money(st.worst),outsizedCnt,worstBar,
                                 SW_Pct(100*bigShare));
      m_out.stackText=StringFormat("max %d open, %.2f lots%s, lost %.2f (%s)",maxConc,lotsAtMax,
                                   (maxConc>=2 && sameDirAtMax ? " same dir" : ""),stackLoss,SW_Pct(100*stackShare));
      m_out.streakText=StringFormat("longest %d losses in a row, %.2f (%s)",streak,streakLoss,SW_Pct(100*streakShare));
      m_out.primary=m_primary;
      m_out.swanVerdict=verdict;
     }
   string drv=(m_primary!="" ? m_primary : (m_swanControlled ? "controlled" : "diffuse"));
   m_swanBrief=StringFormat("SWAN: net %s | %d trades | worst %s | driver: %s%s",
                            SW_Money(st.net),st.trades,SW_Money(st.worst),drv,(nflags>1 ? " (+combo)" : ""));
  }

//+------------------------------------------------------------------+
string CSingleWorldEvaluator::SectionOverall(void)
  {
   Add("");
   Add("=== 3) CONTEXT ===");
   if(m_all.trades==0)
     {
      Add("  NO TRADES FOUND on "+m_symbol+" ("+m_source+
          "). Run the EA in the Strategy Tester on this custom symbol (custom symbols can't be traded live).");
      return("");
     }
   double nonSwan=m_all.net-m_swanNet;
   bool structural=(m_flagStack || m_flagStreak || m_flagRisk);
   string ctx;
   if(!m_swanExposed)
      ctx="Context: the EA was never exposed to a shock, so this run says nothing about its tail risk.";
   else
      if(m_swanHits<m_lim.hits && !structural)
         ctx=StringFormat("Context: the EA was in a position during only %d of %d shocks, so its tail risk is barely tested.",
                          m_swanHits,ArraySize(m_epi));
   else
      if(m_swanControlled)
         ctx="Context: tail shocks were absorbed. There is no sign of a tail-risk or exposure problem in this world.";
      else
         if(m_flagBig && !structural)
            ctx="Context: this looks like an EXTREME TAIL-SHOCK OUTLIER. One or a few candles blew through normal "+
                "stops (gap/spike), but exposure and sizing look sane. A hard max-loss or guaranteed stop caps it. "+
                "Otherwise it's the price of holding through rare events.";
         else
            if(structural)
              {
               string why="";
               if(m_flagStack)
                  why+="positions stacked into the shock";
               if(m_flagStreak)
                  why+=(why!="" ? ", " : "")+"repeated back-to-back losses (no circuit breaker)";
               if(m_flagRisk)
                  why+=(why!="" ? ", " : "")+"risk per trade too large";
               ctx="Context: this is a STRUCTURAL EXPOSURE / RISK-CONTROL ISSUE, not bad luck: "+why+
                   ". The same pattern will repeat on any future shock.";
              }
            else
               ctx="Context: losses in shock windows are diffuse ordinary losses. The EA simply has no edge in high-stress bars.";
   Add("  "+ctx);
   Add(StringFormat("  Net in normal market time %s vs in black swans %s.",SW_Money(nonSwan),SW_Money(m_swanNet)));
   Add("  (The decision is made by fixed rules in section 5, nowhere else.)");
   if(HasOut())
      m_out.context=ctx;
   return("");
  }

//+------------------------------------------------------------------+
//| 4) How hard did this world actually test the EA, and what would  |
//| it take to test it harder? Random shocks only bite while the EA  |
//| holds a position, so the advice scales with its time in market.  |
//+------------------------------------------------------------------+
void CSingleWorldEvaluator::SectionCoverage(void)
  {
   Add("");
   Add("=== 4) STRESS COVERAGE ===");
   int ne=ArraySize(m_epi);
//--- world span and length in bars
   datetime w0=0,w1=0;
   int bars=0;
   for(int s=0;s<ArraySize(m_seg);s++)
     {
      int e=m_seg[s];
      if(w0==0 || m_ev[e].time<w0)
         w0=m_ev[e].time;
      if(m_ev[e].endTime>w1)
         w1=m_ev[e].endTime;
      bars=MathMax(bars,m_ev[e].endBarIndex+1);
     }
   for(int p=0;p<ne;p++)
     {
      int e=m_epi[p];
      if(w0==0 || m_ev[e].time<w0)
         w0=m_ev[e].time;
      if(m_ev[e].endTime>w1)
         w1=m_ev[e].endTime;
      bars=MathMax(bars,m_ev[e].endBarIndex+1);
     }
   if(HasOut())
     {
      m_out.worldFrom=w0;
      m_out.worldTo=w1;
      m_out.worldBars=bars;
      m_out.swanHits=m_swanHits;
      m_out.swanTotal=ne;
      m_out.swanLimited=(ne>0 && m_swanHits<m_lim.hits);
      m_out.targetHits=m_targetHits;
     }
   if(w0==0 || w1<=w0)
     {
      Add("  World span unknown (no events file), so coverage can't be estimated.");
      return;
     }
   double T=(double)(w1-w0);

//--- time in market: union of position intervals inside the world (sort by open time via packed keys)
   int nt=ArraySize(m_tr);
   long keys[];
   ArrayResize(keys,nt);
   for(int i=0;i<nt;i++)
      keys[i]=((long)m_tr[i].openTime<<20)|(long)(i&0xFFFFF);
   if(nt>0)
      ArraySort(keys);
   double inMkt=0;
   int positions=0;
   datetime c0=0,c1=0;
   for(int j=0;j<nt;j++)
     {
      int i=(int)(keys[j]&0xFFFFF);
      datetime a=MathMax(m_tr[i].openTime,w0),b=MathMin(m_tr[i].closeTime,w1);
      if(b<a)
         continue;
      positions++;
      if(c1==0)
        { c0=a; c1=b; continue; }
      if(a<=c1)
        { if(b>c1) c1=b; }
      else
        {
         inMkt+=(double)(c1-c0);
         c0=a;
         c1=b;
        }
     }
   if(c1>0)
      inMkt+=(double)(c1-c0);
   double f=inMkt/T;

//--- chance that one randomly placed shock window catches a position
   double W=0;
   int    A=5;
   if(ne>0)
     {
      int sumA=0;
      for(int p=0;p<ne;p++)
        {
         W+=(double)(m_ev[m_epi[p]].endTime-m_ev[m_epi[p]].time);
         sumA+=m_ev[m_epi[p]].endBarIndex-m_ev[m_epi[p]].barIndex;
        }
      W/=ne;
      A=sumA/ne;
     }
   else
      W=6.0*m_barSec;
   double pEst=MathMin(0.95,f+positions*W/T);
   double pObs=(ne>0 ? (double)m_swanHits/ne : 0.0);
   double pHit=(m_swanHits>=3 ? pObs : MathMax(pEst,pObs));
   int    rec=(pHit>0 ? (int)MathCeil(m_targetHits/pHit) : 0);
   int    cap=(bars>0 ? (int)((bars-A-1-MathMin(20,bars/10))/(2.5*(A+2))) : 0);
   bool   capped=(cap>0 && rec>cap);
   if(capped)
      rec=cap;

//--- regimes: how many more bars until every traded regime has enough trades to judge
   int recLook=0;
   for(int s=0;s<ArraySize(m_segTrades);s++)
      if(m_segTrades[s]>0 && m_segTrades[s]<SW_MIN_REGIME_TRADES && bars>0)
         recLook=MathMax(recLook,(int)MathCeil(bars*(double)SW_MIN_REGIME_TRADES/m_segTrades[s]));

   Add(StringFormat("  Time in market: %.1f%% of the stress period (%d positions). Each shock had about a %.0f%% chance "
                    "of catching a position.",100.0*f,positions,100.0*pHit));
   if(ne>0)
      Add(StringFormat("  Shock hits: %d of %d black swans caught the EA in a position (target %d).",m_swanHits,ne,m_targetHits));
   double recPct=(bars>0 ? 100.0*rec*(A+1)/bars : 0.0);
   if(ne>0 && m_swanHits<m_targetHits && rec>ne)
      Add(StringFormat("  To reach ~%d hits: rebuild with about %.1f%% black-swan time (~%d shocks)%s.",m_targetHits,recPct,rec,
                       (capped ? " (the most this world can hold; use more lookback bars for more)" : "")));
   if(recLook>0)
      Add(StringFormat("  To get at least %d trades in every regime type: rebuild with about %d lookback bars (now %d).",
                       SW_MIN_REGIME_TRADES,recLook,bars));
   if(HasOut())
     {
      m_out.inMarketPct=100.0*f;
      m_out.pHit=pHit;
      m_out.recSwans=(ne>0 && m_swanHits<m_targetHits && rec>ne ? rec : 0);
      m_out.recSwanPct=(m_out.recSwans>0 ? recPct : 0.0);
      m_out.recCapped=capped;
      m_out.recLookback=recLook;
     }
  }

//+------------------------------------------------------------------+
//| Balance each position was opened with = deposit + PnL of every   |
//| position closed at or before its open time. Risk is measured     |
//| against this, like drawdown, so a compounding EA that grows the  |
//| account 200x is not judged against its starting deposit.         |
//+------------------------------------------------------------------+
void CSingleWorldEvaluator::ComputeBalances(void)
  {
   int n=ArraySize(m_tr);
   if(n==0)
      return;
   long keys[];
   ArrayResize(keys,n);
   for(int i=0;i<n;i++)
      keys[i]=((long)m_tr[i].closeTime<<20)|(long)(i&0xFFFFF);
   ArraySort(keys);
   long   ct[];
   double cum[];                       // cum[j] = balance after the first j+1 closes
   ArrayResize(ct,n);
   ArrayResize(cum,n);
   double bal=m_deposit;
   for(int j=0;j<n;j++)
     {
      int i=(int)(keys[j]&0xFFFFF);
      ct[j]=(long)m_tr[i].closeTime;
      bal+=m_tr[i].pnl;
      cum[j]=bal;
     }
   for(int i=0;i<n;i++)
     {
      long t=(long)m_tr[i].openTime;
      int lo=0,hi=n;                   // count of closes with time <= t
      while(lo<hi)
        {
         int mid=(lo+hi)/2;
         if(ct[mid]<=t)
            lo=mid+1;
         else
            hi=mid;
        }
      double b=(lo>0 ? cum[lo-1] : m_deposit);
      m_tr[i].balOpen=(b>0 ? b : 0.0);
     }
  }

//--- a trade's P&L in % of the balance it was opened with (account blown: whole loss = 100%)
double CSingleWorldEvaluator::PnlPct(const int i) const
  {
   double b=m_tr[i].balOpen;
   if(b<=0)
      return(m_tr[i].pnl<0 ? -100.0 : 0.0);
   return(100.0*m_tr[i].pnl/b);
  }

//+------------------------------------------------------------------+
//| Balance path with every trade's PnL multiplied by f (lot factor) |
//| -> max drawdown in % of the running peak                         |
//+------------------------------------------------------------------+
void CSingleWorldEvaluator::SimDrawdown(const int &ord[],const double f,double &ddPct,double &ddMoney,
                                        datetime &peakT,datetime &troughT,double &peakBal,double &troughBal)
  {
   double bal=m_deposit,peak=m_deposit;
   datetime pk=(ArraySize(ord)>0 ? m_tr[ord[0]].openTime : 0);
   ddPct=0;
   ddMoney=0;
   peakT=0;
   troughT=0;
   peakBal=m_deposit;
   troughBal=m_deposit;
   for(int j=0;j<ArraySize(ord);j++)
     {
      int i=ord[j];
      bal+=m_tr[i].pnl*f;
      if(bal>peak)
        {
         peak=bal;
         pk=m_tr[i].closeTime;
        }
      double dd=peak-bal;
      double pct=(peak>0 ? 100.0*dd/peak : 0.0);
      if(pct>ddPct)
        {
         ddPct=pct;
         ddMoney=dd;
         peakT=pk;
         troughT=m_tr[i].closeTime;
         peakBal=peak;
         troughBal=bal;
        }
     }
  }

//+------------------------------------------------------------------+
//| 5) DECISION: fixed rules, one verdict.                           |
//|  RISK depends on lot size: checked as tested and with every      |
//|  trade's PnL rescaled to 2% and 1% risk (PnL x lot factor; no    |
//|  re-run). A rescaled column only counts as a fix if its lot,     |
//|  rounded down to the volume step, is still >= the minimum lot.   |
//|  EDGE is lot-size independent; the payoff-ratio row says what    |
//|  stop/exit design has to change.                                 |
//+------------------------------------------------------------------+
string CSingleWorldEvaluator::SectionDecision(void)
  {
   Add("");
   Add("=== 5) DECISION ===");
   string ea=(m_expert!="" ? m_expert : "this EA");
   int n=ArraySize(m_tr);
   if(n==0)
     {
      Add("  DECISION: "+SW_V_NOEDGE+": no trades to judge.");
      if(HasOut())
        {
         m_out.decision=SW_V_NOEDGE;
         m_out.decisionWhy="No trades were found in the report, so there is nothing to judge.";
         m_out.takeaway=SW_V_NOEDGE+": "+m_out.decisionWhy;
         m_out.takeawayHead=SW_V_NOEDGE;
         ArrayResize(m_out.reasons,1);
         m_out.reasons[0]="No trades were found in the report.";
        }
      return(SW_V_NOEDGE);
     }
//--- trades in close-time order
   long keys[];
   ArrayResize(keys,n);
   for(int i=0;i<n;i++)
      keys[i]=((long)m_tr[i].closeTime<<20)|(long)(i&0xFFFFF);
   ArraySort(keys);
   int ord[];
   ArrayResize(ord,n);
   for(int j=0;j<n;j++)
      ord[j]=(int)(keys[j]&0xFFFFF);

//--- wins / losses; typical loss = median loss (1R); typical lot = median lot
   double losses[],vols[];
   ArrayResize(losses,0);
   ArrayResize(vols,n);
   double grossWin=0,grossLoss=0;
   int    nWin=0,nLoss=0;
   for(int i=0;i<n;i++)
     {
      vols[i]=m_tr[i].volume;
      if(m_tr[i].pnl>0)
        { grossWin+=m_tr[i].pnl; nWin++; }
      else
         if(m_tr[i].pnl<0)
           {
            grossLoss+=-m_tr[i].pnl;
            nLoss++;
            int k=ArraySize(losses);
            ArrayResize(losses,k+1);
            losses[k]=-m_tr[i].pnl;
           }
     }
   ArraySort(losses);
   ArraySort(vols);
   double typLoss=(nLoss>0 ? losses[nLoss/2] : 0.0);
   double lotNow =vols[n/2];
   double minLot =SymbolInfoDouble(m_symbol,SYMBOL_VOLUME_MIN);
   double lotStep=SymbolInfoDouble(m_symbol,SYMBOL_VOLUME_STEP);
   if(minLot<=0)
      minLot=0.01;
   if(lotStep<=0)
      lotStep=minLot;
   double avgWin =(nWin>0 ? grossWin/nWin : 0.0);
   double avgLoss=(nLoss>0 ? grossLoss/nLoss : 0.0);

//--- most positions open at the same time (closes first on equal times)
   long opens[],closes[];
   ArrayResize(opens,n);
   ArrayResize(closes,n);
   for(int i=0;i<n;i++)
     {
      opens[i]=(long)m_tr[i].openTime;
      closes[i]=(long)m_tr[i].closeTime;
     }
   ArraySort(opens);
   ArraySort(closes);
   int maxOpen=0,cur=0,a=0,b=0;
   while(a<n)
     {
      if(b<n && closes[b]<=opens[a])
        { cur--; b++; }
      else
        {
         cur++;
         a++;
         if(cur>maxOpen)
            maxOpen=cur;
        }
     }

//--- OPEN RISK: the most that would have been lost if every open position hit its entry stop at the same moment, in %
//    of the balance then. The old figure (positions x typical CLOSED loss) never looked at stops, so an EA that
//    trails its stops or holds losers without one looked safe. Trailed stops are not in the report: upper estimate.
   double slMoney[];
   long   okeys[];
   ArrayResize(slMoney,n);
   ArrayResize(okeys,n);
   int noStop=0,nStop=0;
   for(int i=0;i<n;i++)
     {
      okeys[i]=((long)m_tr[i].openTime<<20)|(long)(i&0xFFFFF);
      slMoney[i]=0;
      if(m_tr[i].slDist>=0)
        {
         slMoney[i]=m_tr[i].slDist*m_x.valuePerPrice*m_tr[i].volume;
         nStop++;
        }
      else
         if(m_tr[i].slDist>-1.5)          // SW_SL_NONE (SW_SL_UNKNOWN is lower)
            noStop++;
     }
   ArraySort(okeys);
   bool     slKnown=(noStop>0 || (nStop>0 && m_x.valuePerPrice>0));
   double   openPct=0,slSum=0;
   int      openCnt=0,slOpen=0;
   datetime openAt=0;
   int      ia=0,ib=0;
   while(ia<n)
     {
      int io=(int)(okeys[ia]&0xFFFFF);
      if(ib<n && m_tr[ord[ib]].closeTime<=m_tr[io].openTime)
        {
         slSum-=slMoney[ord[ib]];
         slOpen--;
         ib++;
        }
      else
        {
         slSum+=slMoney[io];
         slOpen++;
         ia++;
         double p=(m_tr[io].balOpen>0 ? 100.0*slSum/m_tr[io].balOpen : 100.0);
         if(p>openPct)
           {
            openPct=p;
            openCnt=slOpen;
            openAt=m_tr[io].openTime;
           }
        }
     }

//--- every RISK figure is in % of the balance the trade was OPENED with (the base drawdown uses too),
//    never of the starting deposit: a compounding EA would otherwise look ever riskier as it grows
   double lossPct[];
   ArrayResize(lossPct,0);
   double worstPct0=0,pctSum=0,shockPct=0,outsidePct=0;
   for(int i=0;i<n;i++)
     {
      double pp=PnlPct(i);
      pctSum+=pp;
      if(m_tr[i].ep>=0)
         shockPct+=pp;
      else
         outsidePct+=pp;
      if(m_tr[i].pnl<0)
        {
         int k=ArraySize(lossPct);
         ArrayResize(lossPct,k+1);
         lossPct[k]=-pp;
         if(-pp>worstPct0)
            worstPct0=-pp;
        }
     }
   ArraySort(lossPct);
   int nLossPct=ArraySize(lossPct);

//--- RISK: as tested, rescaled to the profile's loss limit and half of it (never scaled UP)
   double risk0=(nLossPct>0 ? lossPct[nLossPct/2] : 0.0);   // typical loss = median, % of balance (1R)
   double target[3];
   target[0]=risk0;
   target[1]=m_lim.risk;
   target[2]=m_lim.risk/2.0;
   double f[3],rk[SW_RISK_ROWS][3],lotAt[3],dep[3];
   bool   rkPass[SW_RISK_ROWS][3],passAt[3],tradable[3];
   bool   eqKnown=(m_x.eqDD>=0);
   datetime pkT=0,trT=0;
   double ddMoney0=0,pkBal=m_deposit,trBal=m_deposit;
   for(int c=0;c<3;c++)
     {
      f[c]=(c==0 || risk0<=0 ? 1.0 : MathMin(1.0,target[c]/risk0));
      double ddPct=0,ddMoney=0,pb=0,tb=0;
      datetime p1,t1;
      SimDrawdown(ord,f[c],ddPct,ddMoney,p1,t1,pb,tb);
      if(c==0)
        {
         pkT=p1;
         trT=t1;
         ddMoney0=ddMoney;
         pkBal=pb;
         trBal=tb;
        }
      rk[0][c]=risk0*f[c];
      rk[1][c]=ddPct;
      rk[2][c]=worstPct0*f[c];
      rk[3][c]=(slKnown ? openPct*f[c] : 0.0);
      //--- floating drawdown: MT5 reports only the maximum as tested, so rescaled columns are an estimate that
      //    shrinks it like the closed drawdown (or like the lot when there is no closed drawdown)
      rk[4][c]=0;
      if(eqKnown)
        {
         rk[4][c]=m_x.eqDD;
         if(c>0)
            rk[4][c]=MathMin(m_x.eqDD,(rk[1][0]>0 ? m_x.eqDD*rk[1][c]/rk[1][0] : m_x.eqDD*f[c]));
        }
      rkPass[0][c]=(rk[0][c]<=m_lim.risk+1e-6);
      rkPass[1][c]=(rk[1][c]<=m_lim.dd);
      rkPass[2][c]=(rk[2][c]<=m_lim.worst);
      rkPass[3][c]=(!slKnown || (noStop==0 && rk[3][c]<=m_lim.open));   // no stop data = not judged
      rkPass[4][c]=(!eqKnown || rk[4][c]<=m_lim.dd);     // unknown = not judged
      passAt[c]=(rkPass[0][c] && rkPass[1][c] && rkPass[2][c] && rkPass[3][c] && rkPass[4][c]);
      lotAt[c]=lotNow*f[c];
      double rounded=MathFloor(lotAt[c]/lotStep+1e-9)*lotStep;
      tradable[c]=(c==0 || rounded>=minLot-1e-9);
      dep[c]=(tradable[c] || lotAt[c]<=0 ? m_deposit : m_deposit*minLot/lotAt[c]);
     }
//--- longest losing streak over the whole test: information only (a normal streak depends on win rate and trades)
   double streakMoney=0;
   int    streak=MaxLossStreak(ord,streakMoney);

//--- RISK badge (sizing only counts if the resized lot is actually tradable)
   string badge;
   int    badgeState;
   double badgeDep=0;
   if(passAt[0])
     {
      badge="PASS";
      badgeState=0;
     }
   else
      if((passAt[1] && tradable[1]) || (passAt[2] && tradable[2]))
        {
         badge="FAIL AS TESTED - PASSES RESCALED";
         badgeState=1;
        }
      else
         if(passAt[1] || passAt[2])
           {
            badgeDep=(passAt[1] ? dep[1] : dep[2]);
            if(passAt[1] && passAt[2])
               badgeDep=MathMin(dep[1],dep[2]);
            badge=StringFormat("FAIL AS TESTED - PASSES RESCALED ONLY WITH DEPOSIT >= %.0f",MathCeil(badgeDep));
            badgeState=2;
           }
         else
           {
            badge="FAIL";
            badgeState=3;
           }

//--- EDGE (lot-size independent)
   double pf   =(grossLoss>0 ? grossWin/grossLoss : (grossWin>0 ? 99.0 : 0.0));
   double wr   =100.0*nWin/n;
   double be   =(avgWin+avgLoss>0 ? 100.0*avgLoss/(avgWin+avgLoss) : 100.0);
   double ratio=(avgLoss>0 ? avgWin/avgLoss : 99.0);
   double rStar=(nWin>0 ? m_lim.pf*nLoss/nWin : 99.0);
   double tgtLoss=(rStar>0 ? avgWin/rStar : 0.0);
   double tgtWin =avgLoss*rStar;
   double pctCut =(avgLoss>0 ? 100.0*(1.0-tgtLoss/avgLoss) : 0.0);
   double pctRaise=(avgWin>0 ? 100.0*(tgtWin/avgWin-1.0) : 0.0);
   double expR =(risk0>0 ? (pctSum/n)/risk0 : 0.0);    // average trade in R, both in % of balance
   double cost =MathMax(0.0,-m_swanNet);
   double outside=m_all.net-m_swanNet;
   int    ne=ArraySize(m_epi);
   bool   erasedAll=(cost>0 && (outside<=0 || cost>=outside));
   double erase=(cost<=0 ? 0.0 : (erasedAll ? 100.0 : 100.0*cost/outside));
   string edName[SW_EDGE_ROWS],edValue[SW_EDGE_ROWS],edLimit[SW_EDGE_ROWS];
   int    edState[SW_EDGE_ROWS];
   edName[0]="Trades";
   edValue[0]=IntegerToString(n);
   edLimit[0]=StringFormat("min %d",m_lim.trades);
   edState[0]=(n>=m_lim.trades ? 1 : 0);
   edName[1]="Profit factor";
   edValue[1]=DoubleToString(pf,2);
   edLimit[1]=StringFormat("min %.2f",m_lim.pf);
   edState[1]=(pf>=m_lim.pf ? 1 : 0);
   edName[2]="Win rate";
   edValue[2]=StringFormat("%.1f%%",wr);
   edLimit[2]=StringFormat("breakeven %.1f%%",be);
   edState[2]=(wr>be ? 1 : 0);
   edName[3]="Wins to cover 1 loss";
   edValue[3]=SW_WinsToCover(ratio);            // passes when ratio >= rStar, i.e. wins to cover <= 1/rStar
   edLimit[3]="max "+SW_WinsToCover(rStar);
   edState[3]=(ratio>=rStar ? 1 : 0);
   edName[4]="Expectancy";
   edValue[4]=StringFormat("%+.2fR",expR);
   edLimit[4]=StringFormat("min %+.2fR",m_lim.expR);
   edState[4]=(expR>=m_lim.expR ? 1 : 0);
   edName[5]="Shock damage";
   if(ne==0 || m_swanHits<m_lim.hits)
     {
      edValue[5]=(ne==0 ? "no shocks" : StringFormat("untested (%d hits)",m_swanHits));
      edLimit[5]=StringFormat("needs %d+ hits",m_lim.hits);
      edState[5]=-1;
     }
   else
     {
      edValue[5]=(cost<=0 ? "none" : (erasedAll ? "erased all" : StringFormat("%.0f%% of profit",erase)));
      edLimit[5]=StringFormat("max %.0f%%",m_lim.shock);
      edState[5]=(!erasedAll && erase<=m_lim.shock ? 1 : 0);
     }
   bool edgePass=true;
   int  firstEdgeFail=-1;
   for(int i=0;i<SW_EDGE_ROWS;i++)
      if(edState[i]!=1)
        {
         edgePass=false;
         if(firstEdgeFail<0)
            firstEdgeFail=i;
        }
   bool edgeNotProven=(!edgePass && edState[firstEdgeFail]==-1);
   string edgeAction=StringFormat("To reach PF %.2f at a %.1f%% win rate, wins to cover 1 loss must fall from %s to %s or less. "
                                  "Cut the average loss ~%.0f%% (%s -> %s) via stop distance/exits, or raise the "
                                  "average win ~%.0f%% (%s -> %s).",m_lim.pf,wr,SW_WinsToCover(ratio),
                                  SW_WinsToCover(rStar),pctCut,SW_Num(avgLoss),SW_Num(tgtLoss),
                                  pctRaise,SW_Num(avgWin),SW_Num(tgtWin));

//--- EXTRA COST (spread / slippage): the same trades, each charged an extra round-trip cost = price x lot x money per
//    price move. 1R stays the tested typical loss, so the drop isn't hidden. An estimate and never part of the
//    verdict: a wider spread could also change which trades open or stop out, which only a re-test shows.
   bool   frFixed=(m_x.fixedPoints>0 && m_x.point>0);
   double frStep =(frFixed ? m_x.fixedPoints*m_x.point : m_x.spread);
   double frPct=0;                                     // all trades together: % of balance per 1.0 of extra price
   for(int i=0;i<n;i++)
      if(m_tr[i].balOpen>0)
         frPct+=100.0*m_x.valuePerPrice*m_tr[i].volume/m_tr[i].balOpen;
   double frBreak=(frPct>0 ? pctSum/frPct : 0.0);      // extra price per trade at which expectancy is 0
   bool   frHave =(frPct>0 && frStep>0 && risk0>0);
   double frExp  =(frHave ? expR-frStep*frPct/n/risk0 : 0.0);
   string frWhat =(frFixed ? StringFormat("+%g points",m_x.fixedPoints) : "2x spread");
   string frName ="Edge at "+frWhat;
   string frValue="n/a";
   string frLimit="not measurable";
   int    frState=-1;
   if(frHave)
     {
      frValue=StringFormat("%+.2fR",frExp);
      frState=(frExp>0 ? 1 : 0);
      if(pctSum<=0)
         frLimit="no edge as tested";
      else
         if(frFixed)
            frLimit=StringFormat("gone at +%.0f points",frBreak/m_x.point);
         else
            frLimit=StringFormat("gone at %.1fx spread",1.0+frBreak/m_x.spread);
     }
   else
      if(frPct>0 && pctSum>0)
        {
         frName="Breakeven extra cost";
         frValue=PriceText(frBreak);
         frLimit=(frStep>0 ? "price, per trade" : "no spread data");
        }

//--- shocks: trades caught, share closed in profit / in loss, with the amounts
   string shockLine;
   if(ne==0)
      shockLine="Shocks: none were injected into this world.";
   else
      if(m_swanTrades==0)
         shockLine=StringFormat("Shocks: no trades were caught in any of the %d shocks.",ne);
      else
         shockLine=StringFormat("Shocks: %d trades caught in shocks. %.1f%% closed in profit (%s), %.1f%% closed in loss (%s). "
                                "Net %s.",m_swanTrades,100.0*m_swanWins/m_swanTrades,SW_Money(m_swanGrossWin),
                                100.0*m_swanLosses/m_swanTrades,SW_Money(-m_swanGrossLoss),SW_Money(m_swanNet));

//--- the decision (one rule fires)
   string riskNames[SW_RISK_ROWS]={"loss per trade","closed drawdown","worst trade","open risk","floating drawdown"};
   double riskLim[SW_RISK_ROWS];
   riskLim[0]=m_lim.risk;
   riskLim[1]=m_lim.dd;
   riskLim[2]=m_lim.worst;
   riskLim[3]=m_lim.open;
   riskLim[4]=m_lim.dd;
   int firstRiskFail=-1;
   for(int r=0;r<SW_RISK_ROWS;r++)
      if(!rkPass[r][0])
        { firstRiskFail=r; break; }
   int fixAt=(passAt[1] ? 1 : (passAt[2] ? 2 : -1));
   string decision,why;
   if(!edgePass)
     {
      decision=SW_V_NOEDGE;
      if(edgeNotProven)
         why="Not proven: "+edName[firstEdgeFail]+" "+edValue[firstEdgeFail]+" ("+edLimit[firstEdgeFail]+").";
      else
         if(edState[2]==0)
            why=StringFormat("Wins %.1f%% of trades but needs %.1f%%: average loss is %.2fx average win. "
                             "Changing the lot size can't fix that.",wr,be,(avgWin>0 ? avgLoss/avgWin : 0.0));
         else
            why=edName[firstEdgeFail]+" "+edValue[firstEdgeFail]+" ("+edLimit[firstEdgeFail]+
                "). Changing the lot size can't fix that.";
     }
   else
      if(passAt[0])
        {
         decision=SW_V_ROBUST;
         why=StringFormat("Edge and risk both pass at the tested size (%s risk per trade).",SW_BalPct(risk0));
        }
      else
         if(fixAt>0)
           {
            decision=SW_V_RISK;     // risk passes once rescaled
            why=StringFormat("Edge passes, but %s is %s (limit %.0f%%) as tested; at %.1f%% risk per trade every "
                             "risk limit passes.",riskNames[firstRiskFail],
                             SW_RiskText(firstRiskFail,rk[firstRiskFail][0],noStop),riskLim[firstRiskFail],
                             target[fixAt]);
           }
         else
           {
            decision=SW_V_RISK;     // risk fails even rescaled (same label; WHY line 1 says which)
            int r2=0;
            for(int r=0;r<SW_RISK_ROWS;r++)
               if(!rkPass[r][2])
                 { r2=r; break; }
            why=StringFormat("Risk can't be sized away: even at %.1f%% per trade, %s is %s (limit %.0f%%).",
                             target[2],riskNames[r2],SW_RiskText(r2,rk[r2][2],noStop),riskLim[r2]);
           }

//--- WHY. Order: (A) the lines that caused the verdict, (B) other failed checks, (C) context. A and B are sorted by
//    severity = how far past the benchmark (max limit: value/limit; min limit: limit/value; value <= 0 against a
//    min benchmark = most severe). C is sorted by the size of its % figure. RISK TOO HIGH pins its rescale finding
//    first. Percentages only, never money.
   string rsn[];
   int    rgrp[];        // -1 pinned, 0 caused the verdict, 1 other failed check, 2 context
   double rsev[];
   int nr=0;
   int gRisk=(decision==SW_V_RISK ? 0 : 1);   // failed RISK checks cause RISK TOO HIGH; otherwise they are "other"
   int gEdge=(decision==SW_V_NOEDGE ? 0 : 1);

//--- (pinned) RISK TOO HIGH covers both risk cases, so line 1 states which one it is (a finding, not advice)
   if(decision==SW_V_RISK)
     {
      int ld=(int)MathMax(0,MathCeil(-MathLog10(lotStep)-1e-9));
      int at=-1;                       // first rescaled level that passes and is tradable
      for(int c=1;c<=2 && at<0;c++)
         if(passAt[c] && tradable[c])
            at=c;
      string line1;
      if(at>0)
        {
         double lotR=MathFloor(lotAt[at]/lotStep+1e-9)*lotStep;
         line1=StringFormat("Risk passes at %g%% per trade (lot %s).",target[at],DoubleToString(lotR,ld));
        }
      else
         if(fixAt>0)
           {
            int c=(passAt[1] && passAt[2] ? (dep[2]<dep[1] ? 2 : 1) : fixAt);
            line1=StringFormat("Risk passes at %g%% per trade only with a deposit of %s or more (minimum lot %s).",
                               target[c],SW_Num(MathCeil(dep[c])),DoubleToString(minLot,ld));
           }
         else
           {
            int r2=0;
            for(int r=0;r<SW_RISK_ROWS;r++)
               if(!rkPass[r][2])
                 { r2=r; break; }
            line1=StringFormat("Risk fails even at %g%% per trade: %s is %s (limit %.0f%%).",target[2],
                               riskNames[r2],SW_RiskText(r2,rk[r2][2],noStop),riskLim[r2]);
           }
      nr=SW_AddReason(rsn,rgrp,rsev,line1,-1,0);
     }

//--- failed RISK checks
   if(!rkPass[0][0])
      nr=SW_AddReason(rsn,rgrp,rsev,StringFormat("A typical losing trade costs %s of the balance (limit %.0f%%), "
                      "across %d losing trades.",SW_BalPct(risk0),m_lim.risk,nLoss),gRisk,SW_SevMax(rk[0][0],m_lim.risk));
//    closed and floating drawdown share one line when closed fails, so one problem doesn't fill two of the four lines
   if(!rkPass[1][0])
     {
      string ddTxt="Closed drawdown "+SW_BalPct(rk[1][0]);
      if(eqKnown)
         ddTxt+=", floating "+SW_BalPct(rk[4][0]);
      ddTxt+=StringFormat(" (limit %.0f%%), %s to %s on closed trades.",m_lim.dd,TimeToString(pkT,TIME_DATE),
                          TimeToString(trT,TIME_DATE));
      nr=SW_AddReason(rsn,rgrp,rsev,ddTxt,gRisk,SW_SevMax(MathMax(rk[1][0],rk[4][0]),m_lim.dd));
     }
   else
      if(!rkPass[4][0])
         nr=SW_AddReason(rsn,rgrp,rsev,StringFormat("Floating drawdown %s (limit %.0f%%); on closed trades alone "
                         "it is %s.",SW_BalPct(rk[4][0]),m_lim.dd,SW_BalPct(rk[1][0])),gRisk,SW_SevMax(rk[4][0],m_lim.dd));
   if(!rkPass[2][0])
      nr=SW_AddReason(rsn,rgrp,rsev,StringFormat("Worst trade lost %s of the balance it was opened with (limit "
                      "%.0f%%).",SW_BalPct(rk[2][0]),m_lim.worst),gRisk,SW_SevMax(rk[2][0],m_lim.worst));
   if(!rkPass[3][0])
     {
      if(noStop>0)
         nr=SW_AddReason(rsn,rgrp,rsev,StringFormat("%d of %d trades were opened without a stop loss, so the open risk "
                         "has no limit (max %.0f%%).",noStop,n,m_lim.open),gRisk,SW_SEV_WORST);
      else
         nr=SW_AddReason(rsn,rgrp,rsev,StringFormat("Open risk %s (limit %.0f%%): the loss if all %d open %s had hit "
                         "the entry stop on %s.",SW_BalPct(rk[3][0]),m_lim.open,openCnt,
                         (openCnt==1 ? "position" : "positions"),TimeToString(openAt,TIME_DATE)),gRisk,
                         SW_SevMax(rk[3][0],m_lim.open));
     }

//--- failed (or unproven) EDGE checks, one line each
   string shockTxt=StringFormat("Shocks cost %s of the balance. The EA held positions during %d of the %d %s "
                                "(%d %s). In normal market time the EA made %s.",SW_BalPct(MathMax(0.0,-shockPct)),m_swanHits,
                                ne,(ne==1 ? "shock" : "shocks"),m_swanTrades,(m_swanTrades==1 ? "trade" : "trades"),
                                (outsidePct>0 ? "+" : "")+SW_BalPct(outsidePct));
   if(edState[0]!=1)
      nr=SW_AddReason(rsn,rgrp,rsev,StringFormat("Only %d trades (min %d), too few to judge the edge.",n,
                      m_lim.trades),gEdge,SW_SevMin(n,m_lim.trades));
   if(edState[1]!=1)
      nr=SW_AddReason(rsn,rgrp,rsev,StringFormat("Wins don't pay for losses: the average win is %.0f%% of the average "
                      "loss (needs %.0f%%); profit factor %.2f (min %.2f).",100.0*ratio,100.0*rStar,pf,m_lim.pf),
                      gEdge,SW_SevMin(pf,m_lim.pf));
   if(edState[2]!=1)
      nr=SW_AddReason(rsn,rgrp,rsev,StringFormat("Wins %.1f%% of trades; at this payoff the breakeven win rate is %.1f%%.",
                      wr,be),gEdge,SW_SevMin(wr,be));
   if(edState[3]!=1)
      nr=SW_AddReason(rsn,rgrp,rsev,StringFormat("It takes %s average wins to cover one average loss (max %s).",
                      SW_WinsToCover(ratio),SW_WinsToCover(rStar)),gEdge,
                      (ratio<=0 ? SW_SEV_WORST : SW_SevMax(1.0/ratio,(rStar>0 ? 1.0/rStar : 0.0))));
   if(edState[4]!=1)
      nr=SW_AddReason(rsn,rgrp,rsev,StringFormat("Expectancy %+.2fR per trade (min %+.2fR).",expR,m_lim.expR),gEdge,
                      SW_SevMin(expR,m_lim.expR));
   if(edState[5]==-1)
      nr=SW_AddReason(rsn,rgrp,rsev,StringFormat("Only %d of %d shocks caught the EA in a position (needs %d+), so "
                      "shock damage is untested.",m_swanHits,ne,m_lim.hits),gEdge,SW_SevMin(m_swanHits,m_lim.hits));
   else
      if(edState[5]==0)
         nr=SW_AddReason(rsn,rgrp,rsev,shockTxt,gEdge,(erasedAll ? SW_SEV_WORST : SW_SevMax(erase,m_lim.shock)));

//--- context: an edge that extra costs would wipe out comes first (it has no % figure to sort by)
   if(frHave && expR>0 && frState==0)
      nr=SW_AddReason(rsn,rgrp,rsev,StringFormat("The edge is gone at %s: estimated expectancy falls from %+.2fR to "
                      "%+.2fR per trade.",frWhat,expR,frExp),2,SW_SEV_WORST);
//--- context: drawdown the closed trades don't show, when neither drawdown failed its check
   if(eqKnown && rkPass[1][0] && rkPass[4][0] && rk[4][0]>=SW_FLOAT_RATIO*rk[1][0] && rk[4][0]-rk[1][0]>=1.0)
     {
      string flTxt;
      if(rk[1][0]<0.1)
         flTxt=StringFormat("Floating drawdown reached %s, while closed trades show almost none.",SW_BalPct(rk[4][0]));
      else
         flTxt=StringFormat("Floating drawdown %s is %.1fx the closed drawdown (%s): closed trades don't show "
                            "all of the risk.",SW_BalPct(rk[4][0]),rk[4][0]/rk[1][0],SW_BalPct(rk[1][0]));
      nr=SW_AddReason(rsn,rgrp,rsev,flTxt,2,rk[4][0]);
     }
   if(!eqKnown)
      nr=SW_AddReason(rsn,rgrp,rsev,"Floating drawdown is not in the tester report, so only closed drawdown was judged.",
                      2,0);
   if(!slKnown)
      nr=SW_AddReason(rsn,rgrp,rsev,"Stop losses are not in the tester report, so open risk was not judged.",2,0);
//--- context: shock losses that did not fail a check, losing regimes (sorted by the size of their %)
   if(cost>0 && ne>0 && edState[5]==1)
      nr=SW_AddReason(rsn,rgrp,rsev,shockTxt,2,MathAbs(shockPct));
   for(int t=0;t<ArraySize(m_typeName);t++)
      if(m_typeTrades[t]>=SW_MIN_REGIME_TRADES && m_typeNet[t]<0)
        {
         double typePct=0;
         for(int i=0;i<n;i++)
            if(m_tr[i].seg>=0 && m_tr[i].seg<ArraySize(m_seg) && m_ev[m_seg[m_tr[i].seg]].regimeLabel==m_typeName[t])
               typePct+=PnlPct(i);
         nr=SW_AddReason(rsn,rgrp,rsev,StringFormat("Loses in %s: %s of the balance over %d trades.",
                         m_typeName[t],SW_BalPct(typePct),m_typeTrades[t]),2,MathAbs(typePct));
        }

//--- ROBUST with nothing to add: one neutral line, no invented conclusions
   if(nr==0 && decision==SW_V_ROBUST)
      nr=SW_AddReason(rsn,rgrp,rsev,"All risk and edge benchmarks passed.",2,0);

//--- order: group first, then severity / size (insertion sort keeps equal lines in the order they were added)
   for(int i=1;i<nr;i++)
     {
      string ts=rsn[i];
      int    tg=rgrp[i];
      double tv=rsev[i];
      int j=i-1;
      while(j>=0 && (rgrp[j]>tg || (rgrp[j]==tg && rsev[j]<tv)))
        {
         rsn[j+1]=rsn[j];
         rgrp[j+1]=rgrp[j];
         rsev[j+1]=rsev[j];
         j--;
        }
      rsn[j+1]=ts;
      rgrp[j+1]=tg;
      rsev[j+1]=tv;
     }

//--- NOTICE (replaces next steps): a statement of coverage, not advice
   string notice=StringFormat("This assessment of %s is based on a single synthetic market world. One world is one "
                              "sample of possible market conditions; %s should be re-tested on additional seeds to "
                              "establish adequate coverage before these results are relied upon.",ea,ea);

//--- text report
   Add(StringFormat("  Benchmarks: risk profile %s, edge profile %s.",m_lim.riskName,m_lim.edgeName));
   Add(StringFormat("  RISK (as tested | rescaled to %.1f%% | rescaled to %.1f%%):",target[1],target[2]));
   for(int r=0;r<SW_RISK_ROWS;r++)
     {
      if(r==4 && !eqKnown)
        {
         Add("    floating drawdown: not in the tester report, not judged");
         continue;
        }
      if(r==3 && !slKnown)
        {
         Add("    open risk: no stop losses in the tester report, not judged");
         continue;
        }
      if(r==3 && noStop>0)
        {
         Add(StringFormat("    open risk         FAIL: %d of %d trades were opened without a stop loss, so it has no "
                          "limit (max %.0f%%)",noStop,n,m_lim.open));
         continue;
        }
      Add(StringFormat("    %-17s %7s %s | %7s %s | %7s %s   limit %.0f%%%s",riskNames[r],
                       SW_BalPct(rk[r][0]),(rkPass[r][0] ? "pass" : "FAIL"),SW_BalPct(rk[r][1]),(rkPass[r][1] ? "pass" : "FAIL"),
                       SW_BalPct(rk[r][2]),(rkPass[r][2] ? "pass" : "FAIL"),riskLim[r],(r==4 ? "  (rescaled = estimate)" : "")));
     }
   if(slKnown && noStop==0)
      Add(StringFormat("    Open risk = every open position hits its entry stop at once; highest on %s with %d open "
                       "(most open at any time: %d). Trailed stops are not in the report.",
                       TimeToString(openAt,TIME_DATE|TIME_MINUTES),openCnt,maxOpen));
   Add(StringFormat("    Longest losing streak: %d trades in a row, %s together (no limit, information only)",streak,
                    SW_Money(-streakMoney)));
   Add(StringFormat("    lot %.2f as tested -> %.4f at %.1f%% (%s) | %.4f at %.1f%% (%s); min lot %.2f, step %.2f",lotNow,
                    lotAt[1],target[1],(tradable[1] ? "tradable" : StringFormat("needs deposit >= %.0f",MathCeil(dep[1]))),
                    lotAt[2],target[2],(tradable[2] ? "tradable" : StringFormat("needs deposit >= %.0f",MathCeil(dep[2]))),
                    minLot,lotStep));
   Add("    RISK: "+badge);
   Add("  EDGE (unchanged by lot size):");
   for(int i=0;i<SW_EDGE_ROWS;i++)
      Add(StringFormat("    %-19s %-18s %-18s %s",edName[i],edValue[i],edLimit[i],
                       (edState[i]==1 ? "pass" : (edState[i]==0 ? "FAIL" : "NOT TESTED"))));
   if(!edgePass && !edgeNotProven)
      Add("    "+edgeAction);
   Add("  EXTRA COST PER TRADE (estimate on the same trades, not part of the verdict):");
   if(frPct<=0)
      Add("    not measurable from this report");
   else
     {
      if(frHave)
        {
         double frMul[4];
         frMul[0]=0.0;
         frMul[1]=0.5;
         frMul[2]=1.0;
         frMul[3]=2.0;
         for(int k=0;k<4;k++)
           {
            double extra=frMul[k]*frStep;
            double gw=0,gl=0;
            for(int i=0;i<n;i++)
              {
               double p=m_tr[i].pnl-extra*m_x.valuePerPrice*m_tr[i].volume;
               if(p>0)
                  gw+=p;
               else
                  gl-=p;
              }
            string lab=(frFixed ? StringFormat("+%g points",frMul[k]*m_x.fixedPoints) :
                        StringFormat("%.1fx spread",1.0+frMul[k]));
            Add(StringFormat("    %-14s extra %-10s expectancy %+.2fR   profit factor %.2f",lab,PriceText(extra),
                             expR-extra*frPct/n/risk0,(gl>0 ? gw/gl : (gw>0 ? 99.0 : 0.0))));
           }
        }
      if(pctSum>0)
        {
         string beTxt="    Breakeven at an extra "+PriceText(frBreak)+" (price) per trade";
         if(m_x.spread>0)
            beTxt+=StringFormat(", %.1fx the typical spread of ",1.0+frBreak/m_x.spread)+PriceText(m_x.spread)+" in total";
         else
            beTxt+="; the world has no spread data";
         Add(beTxt+".");
        }
      else
         Add("    There is no edge as tested, so there is no breakeven cost.");
     }
   Add("  "+shockLine);
   Add("  "+SW_WhyHeading(decision)+":");
   for(int i=0;i<MathMin(nr,4);i++)
      Add(StringFormat("    %d. %s",i+1,rsn[i]));
   Add("  DECISION: "+decision+": "+why);
   Add("  NOTICE: "+notice);

//--- structured output
   if(HasOut())
     {
      m_out.decision=decision;
      m_out.decisionWhy=why;
      m_out.takeaway=decision+": "+why;
      m_out.takeawayHead=decision;
      m_out.edgePass=edgePass;
      m_out.riskPass=passAt[0];
      m_out.eqKnown=eqKnown;
      m_out.slKnown=slKnown;
      m_out.noStop=noStop;
      m_out.lossStreak=streak;
      m_out.frName=frName;
      m_out.frValue=frValue;
      m_out.frLimit=frLimit;
      m_out.frState=frState;
      for(int r=0;r<SW_RISK_ROWS;r++)
         for(int c=0;c<3;c++)
           {
            m_out.rk[r][c]=rk[r][c];
            m_out.rkPass[r][c]=rkPass[r][c];
           }
      for(int c=0;c<3;c++)
        {
         m_out.riskPassAt[c]=passAt[c];
         m_out.lotAt[c]=lotAt[c];
         m_out.depNeeded[c]=dep[c];
         m_out.tradableAt[c]=tradable[c];
        }
      m_out.riskBadge=badge;
      m_out.riskBadgeState=badgeState;
      m_out.lotNow=lotNow;
      m_out.minLot=minLot;
      m_out.lotStep=lotStep;
      m_out.typicalLoss=typLoss;
      m_out.nLoss=nLoss;
      m_out.nWin=nWin;
      m_out.grossLossAll=grossLoss;
      m_out.maxOpen=maxOpen;
      for(int i=0;i<SW_EDGE_ROWS;i++)
        {
         m_out.edName[i]=edName[i];
         m_out.edValue[i]=edValue[i];
         m_out.edLimit[i]=edLimit[i];
         m_out.edState[i]=edState[i];
        }
      m_out.pf=pf;
      m_out.beWinRate=be;
      m_out.expR=expR;
      m_out.avgWin=avgWin;
      m_out.avgLoss=avgLoss;
      m_out.ratio=ratio;
      m_out.rStar=rStar;
      m_out.tgtLoss=tgtLoss;
      m_out.tgtWin=tgtWin;
      m_out.pctCut=pctCut;
      m_out.pctRaise=pctRaise;
      m_out.edgeAction=(!edgePass && !edgeNotProven ? edgeAction : "");
      m_out.shockLine=shockLine;
      m_out.shockCost=cost;
      m_out.outsideNet=outside;
      m_out.erasePct=erase;
      m_out.ddPeakT=pkT;
      m_out.ddTroughT=trT;
      m_out.ddMoney=ddMoney0;
      m_out.ddPeakBal=pkBal;
      m_out.ddTroughBal=trBal;
      ArrayResize(m_out.reasons,MathMin(nr,4));
      for(int i=0;i<MathMin(nr,4);i++)
         m_out.reasons[i]=rsn[i];
      m_out.notice=notice;
     }
   return(decision);
  }

//+------------------------------------------------------------------+
bool CSingleWorldEvaluator::EvaluateTrades(const string symbol,const string source,const SWTrade &trades[],
      const double deposit,const double mult,string &full,string &brief)
  {
   m_symbol=(symbol=="" ? _Symbol : symbol);
   m_source=source;
   m_mult  =MathMax(mult,1.0);
   int nt=ArraySize(trades);
   ArrayResize(m_tr,nt);
   for(int i=0;i<nt;i++)
     {
      m_tr[i]=trades[i];
      m_tr[i].seg=-1;
      m_tr[i].ep=-1;
      m_tr[i].stacked=false;
      if(m_tr[i].openTime==0)
         m_tr[i].openTime=m_tr[i].closeTime;
      if(m_tr[i].closeTime==0)
         m_tr[i].closeTime=m_tr[i].openTime;
     }
   m_deposit=MathMax(deposit,1.0);
   ComputeBalances();
   ArrayResize(m_lines,0);
   ArrayResize(m_seg,0);
   ArrayResize(m_epi,0);
   m_regimeState=-1;
   m_regimeBrief="";
   m_swanBrief="";

   bool haveEvents=SW_LoadEvents(SW_EVENTS_FILE,m_ev,m_where);
   if(!haveEvents)
      ArrayResize(m_ev,0);
   m_barSec=PeriodSeconds(_Period);
   for(int i=0;i<ArraySize(m_ev);i++)
     {
      if(m_ev[i].barSeconds>0)
         m_barSec=m_ev[i].barSeconds;
      int n;
      if(SW_IsRegime(m_ev[i]))
        { n=ArraySize(m_seg); ArrayResize(m_seg,n+1); m_seg[n]=i; }
      else
         if(SW_IsMainSwan(m_ev[i]))
           { n=ArraySize(m_epi); ArrayResize(m_epi,n+1); m_epi[n]=i; }
     }
   AssignWindows();
   if(HasOut())
     {
      m_out.Reset();
      m_out.expert=m_expert;
      m_out.lim=m_lim;
      m_out.symbol=m_symbol;
      m_out.source=m_source;
      m_out.trades=m_all.trades;
      m_out.net=m_all.net;
      m_out.netPct=100.0*m_all.net/m_deposit;
      m_out.winRate=SW_WinRate(m_all);
      m_out.worst=m_all.worst;
      m_out.deposit=m_deposit;
     }

   SectionHeader();
   if(!haveEvents)
     {
      Add("WARNING: "+SW_EVENTS_FILE+" was not found in MQL5\\Files or Common\\Files. Build the world first.");
      if(HasOut())
         m_out.AddWarning("Events file not found: build the world first.");
     }
//--- sanity check: do the trades actually fall inside the world described by the events file?
   if(ArraySize(m_seg)>0 && m_all.trades>0)
     {
      int outside=0;
      for(int i=0;i<ArraySize(m_tr);i++)
         if(m_tr[i].seg<0)
            outside++;
      if(outside*5>m_all.trades)
         Add(StringFormat("WARNING: %d of %d trades were opened OUTSIDE the world's time range. The report probably "
                          "comes from a different/older world, or the tester dates were wrong. Treat this verdict with caution.",
                          outside,m_all.trades));
      if(outside*5>m_all.trades && HasOut())
         m_out.AddWarning(StringFormat("%d of %d trades are outside this world's dates: old report or wrong dates?",
                                       outside,m_all.trades));
     }
   SectionRegime();
   SectionSwan();
   SectionOverall();
   SectionCoverage();
   string take="DECISION: "+SectionDecision();
   Add("==================================================================");
   if(HasOut())
     {
      //--- trade close times + PnL in time order, for the cumulative P&L chart
      int nt=ArraySize(m_tr);
      long keys[];
      ArrayResize(keys,nt);
      for(int i=0;i<nt;i++)
         keys[i]=((long)m_tr[i].closeTime<<20)|(long)(i&0xFFFFF);
      if(nt>0)
         ArraySort(keys);
      ArrayResize(m_out.tClose,nt);
      ArrayResize(m_out.tPnl,nt);
      for(int j=0;j<nt;j++)
        {
         int i=(int)(keys[j]&0xFFFFF);
         m_out.tClose[j]=m_tr[i].closeTime;
         m_out.tPnl[j]=m_tr[i].pnl;
        }
      m_out.valid=true;
     }

   full=Join(m_lines,"\n");
   brief=StringFormat("SINGLE-WORLD STRESS VERDICT (%s) | %d trades | net %s\n%s\n%s\n%s\n(full report: MQL5\\Files\\%s)",
                      m_symbol,m_all.trades,SW_Money(m_all.net),m_regimeBrief,m_swanBrief,take,SW_VERDICT_FILE);
   return(haveEvents);
  }

//+------------------------------------------------------------------+
//| Public API                                                       |
//+------------------------------------------------------------------+
//--- print to the Experts log, write SingleWorld_Verdict.txt (local + Common), optional Comment()
void SW_PublishVerdict(const string full,const string brief,const bool showComment,const long commentChart=0)
  {
   string lines[];
   int n=StringSplit(full,'\n',lines);
   for(int i=0;i<n;i++)
      Print(lines[i]);
   string b=(StringLen(brief)>2000 ? StringSubstr(brief,0,2000) : brief);
   if(showComment)
     {
      if(commentChart==0)
         Comment(b);
      else
         ChartSetString(commentChart,CHART_COMMENT,b);
     }
   SW_WriteText(SW_VERDICT_FILE,full,false);
   SW_WriteText(SW_VERDICT_FILE,full,true);
  }

//--- evaluate a trade list you built yourself (e.g. from a Strategy Tester report)
string SingleWorld_EvaluateTrades(const string symbol,const string source,const SWTrade &trades[],const double deposit,
                                  const double outsizedMult,const bool showComment=true,const long commentChart=0)
  {
   CSingleWorldEvaluator ev;
   string full="",brief="";
   ev.EvaluateTrades(symbol,source,trades,deposit,outsizedMult,full,brief);
   SW_PublishVerdict(full,brief,showComment,commentChart);
   return(full);
  }

//--- dashboard variant: fills `out`, prints to the Experts log, writes the verdict file, no Comment()
string SingleWorld_EvaluateTradesTo(CSWVerdict *out,const string symbol,const string source,const SWTrade &trades[],
                                    const double deposit,const double outsizedMult,const int targetHits,
                                    const string expert,const SWLimits &lim,const SWExtras &extras)
  {
   CSingleWorldEvaluator ev;
   ev.SetOutput(out);
   ev.SetTargetHits(targetHits);
   ev.SetExpert(expert);
   ev.SetLimits(lim);
   ev.SetExtras(extras);
   string full="",brief="";
   ev.EvaluateTrades(symbol,source,trades,deposit,outsizedMult,full,brief);
   SW_PublishVerdict(full,brief,false);
   return(full);
  }

//--- evaluate from inside an EA you have the source of (account / tester history)
string SingleWorld_Evaluate(const string symbol,const long magic,const double outsizedMult,const bool showComment=true)
  {
   string sym=(symbol=="" ? _Symbol : symbol);
   SWTrade tr[];
   double  deposit=0;
   SW_CollectTradesFromHistory(sym,magic,tr,deposit);
   string src="tester/account history, magic "+(magic==0 ? "ALL" : IntegerToString(magic));
   return(SingleWorld_EvaluateTrades(sym,src,tr,deposit,outsizedMult,showComment));
  }

//+------------------------------------------------------------------+
int SingleWorld_DrawMarkersOnChart(const long chartId)
  {
   SWEvent ev[];
   string where;
   if(!SW_LoadEvents(SW_EVENTS_FILE,ev,where))
     {
      Print("SingleWorld: ",SW_EVENTS_FILE," not found, so no markers were drawn");
      return(0);
     }
   return(SW_DrawMarkers(chartId,ev));
  }

#ifndef SW_NO_INPUTS
//--- one-line hooks for the EA under test
void SingleWorld_OnInit(void)
  {
   if(InpDrawChartMarkers && (!MQLInfoInteger(MQL_TESTER) || MQLInfoInteger(MQL_VISUAL_MODE)))
      SingleWorld_DrawMarkersOnChart(ChartID());
  }
void SingleWorld_OnDeinit(const int reason)
  {
   SingleWorld_Evaluate(InpCustomSymbol,InpTargetMagic,InpOutsizedHitMult,true);
  }
#endif

#endif // SINGLEWORLD_EVALUATOR_MQH
//+------------------------------------------------------------------+
