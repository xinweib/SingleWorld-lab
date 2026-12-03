//+------------------------------------------------------------------+
//|                                        SingleWorldGenerator.mqh  |
//|  Builds ONE continuous synthetic market world from real history, |
//|  perturbs it, injects regime changes and black swan shocks.      |
//|                                                                  |
//|  Bars are modelled in log space as (gap, body, upper wick,       |
//|  lower wick) and rebuilt sequentially from an anchor price, so   |
//|  High >= max(Open,Close) and Low <= min(Open,Close) always hold  |
//|  and prices can never go negative.                               |
//+------------------------------------------------------------------+
#ifndef SINGLEWORLD_GENERATOR_MQH
#define SINGLEWORLD_GENERATOR_MQH

#include "SingleWorldCommon.mqh"

enum ENUM_SW_PERTURBATION
  {
   MODE_BAR_SHUFFLE     = 0, // Bar shuffle (permute historical bar shapes)
   MODE_VOL_DRIFT       = 1, // Volatility scaling + drift shifts
   MODE_BLOCK_BOOTSTRAP = 2  // Block bootstrap (keeps short-term autocorrelation)
  };

struct SWGenConfig
  {
   string               sourceSymbol;
   ENUM_TIMEFRAMES      timeframe;
   int                  lookbackBars;
   ulong                seed;
   ENUM_SW_PERTURBATION mode;
   int                  blockSize;
   bool                 regimes;
   int                  regimeSegments;
   double               regimeVolMult;
   double               regimeDriftShift;
   bool                 swans;
   int                  swanCount;
   double               swanMult;
   double               swanSpikeProb;
   int                  swanAftermath;
   int                  digits;
   double               point;
  };

//--- bar shape in log space
struct SWShape
  {
   double            gap;     // ln(Open / prevClose)
   double            body;    // ln(Close / Open)
   double            up;      // ln(High / max(Open,Close))  >= 0
   double            dn;      // ln(min(Open,Close) / Low)   >= 0
   long              vol;
   int               spread;
  };

//+------------------------------------------------------------------+
//| xorshift64 PRNG - reproducible for a given seed                  |
//+------------------------------------------------------------------+
class CSWRandom
  {
private:
   ulong             m_s;
public:
   void              Seed(const ulong s)
     {
      m_s=(s==0 ? 88172645463325252 : s);
      for(int i=0;i<16;i++)
         Next();
     }
   ulong             Next(void)
     {
      m_s^=(m_s<<13);
      m_s^=(m_s>>7);
      m_s^=(m_s<<17);
      return(m_s);
     }
   double            Uniform(void)           { return((double)(Next()>>11)*(1.0/9007199254740992.0)); }
   int               Int(const int n)        { if(n<=1) return(0); int v=(int)(Uniform()*n); return(v>=n ? n-1 : v); }
   bool              Chance(const double p)  { return(Uniform()<p); }
   double            Normal(void)
     {
      double u1=MathMax(Uniform(),1e-12);
      double u2=Uniform();
      return(MathSqrt(-2.0*MathLog(u1))*MathCos(2.0*M_PI*u2));
     }
  };

//+------------------------------------------------------------------+
class CSingleWorldGenerator
  {
private:
   CSWRandom         m_rng;
   string            m_err;
   ulong             m_seedUsed;
   double            m_meanAbsBody;
   double            m_meanRange;
   int               m_swansPlaced;

   double            Clamp(const double v,const double lo,const double hi) { return(v<lo ? lo : (v>hi ? hi : v)); }
   void              Scale(SWShape &s,const double f)                     { s.gap*=f; s.body*=f; s.up*=f; s.dn*=f; }
   void              Perturb(const SWGenConfig &cfg,const SWShape &src[],SWShape &w[]);
   void              BuildRegimes(const SWGenConfig &cfg,const int n,int &segStart[],int &segEnd[],
                                  string &segLabel[],double &segVol[],double &segDrift[],int &segOf[]);
   void              ScheduleSwans(const SWGenConfig &cfg,const int n,int &role[],int &epOf[],
                                   int &afterIdx[],int &swanBar[],int &swanDir[]);
   void              SubPath(const MqlRates &p,const int m,const int stepSec,const int digits,const double pt,
                             MqlRates &out[],int &w);
public:
                     CSingleWorldGenerator(void) : m_err(""),m_seedUsed(0),m_meanAbsBody(0),m_meanRange(0),m_swansPlaced(0) {}
   bool              Build(const SWGenConfig &cfg,MqlRates &rates[],SWEvent &events[]);
   void              SeedRng(const ulong s) { m_rng.Seed(s); }
   //--- expand chart-timeframe bars into continuous M1 bars whose aggregate is exactly the parent bar
   int               ExpandToM1(const MqlRates &parent[],const int barSeconds,const int digits,const double point,
                                MqlRates &m1[],int &stepMinutes);
   string            LastError(void)   const { return(m_err); }
   ulong             SeedUsed(void)    const { return(m_seedUsed); }
   double            MeanRange(void)   const { return(m_meanRange); }
   int               SwansPlaced(void) const { return(m_swansPlaced); }
  };

//+------------------------------------------------------------------+
void CSingleWorldGenerator::Perturb(const SWGenConfig &cfg,const SWShape &src[],SWShape &w[])
  {
   int n=ArraySize(src);
   ArrayResize(w,n);
   if(cfg.mode==MODE_BAR_SHUFFLE)
     {
      int idx[];
      ArrayResize(idx,n);
      for(int i=0;i<n;i++)
         idx[i]=i;
      for(int i=n-1;i>0;i--)
        {
         int j=m_rng.Int(i+1);
         int tmp=idx[i];
         idx[i]=idx[j];
         idx[j]=tmp;
        }
      for(int i=0;i<n;i++)
         w[i]=src[idx[i]];
     }
   else
      if(cfg.mode==MODE_BLOCK_BOOTSTRAP)
        {
         int B=MathMax(1,MathMin(cfg.blockSize,n));
         int k=0;
         while(k<n)
           {
            int s=m_rng.Int(n-B+1);
            for(int j=0;j<B && k<n;j++,k++)
               w[k]=src[s+j];
           }
        }
      else // MODE_VOL_DRIFT
        {
         double lv=0.0,drift=0.0;
         int    left=0;
         double lvMin=MathLog(0.4),lvMax=MathLog(2.5);
         for(int i=0;i<n;i++)
           {
            if(left<=0)
              {
               left =40+m_rng.Int(81);
               drift=(2.0*m_rng.Uniform()-1.0)*0.35*m_meanAbsBody;
              }
            left--;
            lv=Clamp(0.97*lv+0.10*m_rng.Normal(),lvMin,lvMax);
            w[i]=src[i];
            Scale(w[i],MathExp(lv));
            w[i].body+=drift;
           }
        }
  }

//+------------------------------------------------------------------+
void CSingleWorldGenerator::BuildRegimes(const SWGenConfig &cfg,const int n,int &segStart[],int &segEnd[],
      string &segLabel[],double &segVol[],double &segDrift[],int &segOf[])
  {
   ArrayResize(segOf,n);
   ArrayInitialize(segOf,-1);
   int k=0;
   if(cfg.regimes)
      k=(int)Clamp(cfg.regimeSegments,1,MathMax(1,n/20));
   ArrayResize(segStart,k);
   ArrayResize(segEnd,k);
   ArrayResize(segLabel,k);
   ArrayResize(segVol,k);
   ArrayResize(segDrift,k);
   if(k==0)
      return;

//--- boundaries with +/-15% jitter, at least 5 bars per segment
   double base=n/(double)k;
   segStart[0]=0;
   for(int s=1;s<k;s++)
     {
      int nominal=(int)MathRound(s*base);
      int jitter =(int)MathRound((2.0*m_rng.Uniform()-1.0)*0.15*base);
      segStart[s]=(int)Clamp(nominal+jitter,segStart[s-1]+5,n-5*(k-s));
     }
   for(int s=0;s<k;s++)
      segEnd[s]=(s<k-1 ? segStart[s+1]-1 : n-1);

//--- the first three segments always cover compression, expansion and trend (shuffled)
   string three[3];
   three[0]="QUIET_RANGE";
   three[1]="HIGH_VOL_EXPANSION";
   three[2]=(m_rng.Chance(0.5) ? "TREND_UP" : "TREND_DOWN");
   for(int i=2;i>0;i--)
     {
      int j=m_rng.Int(i+1);
      string tmp=three[i];
      three[i]=three[j];
      three[j]=tmp;
     }
   string pool[4];
   pool[0]="QUIET_RANGE";
   pool[1]="HIGH_VOL_EXPANSION";
   pool[2]="TREND_UP";
   pool[3]="TREND_DOWN";

   double volMult=MathMax(cfg.regimeVolMult,0.01);
   for(int s=0;s<k;s++)
     {
      if(s<3)
         segLabel[s]=three[s];
      else
        {
         string pick=segLabel[s-1];
         while(pick==segLabel[s-1])
            pick=pool[m_rng.Int(4)];
         segLabel[s]=pick;
        }
      segVol[s]=1.0;
      segDrift[s]=0.0;
      if(segLabel[s]=="QUIET_RANGE")
         segVol[s]=1.0/volMult;
      else
         if(segLabel[s]=="HIGH_VOL_EXPANSION")
            segVol[s]=volMult;
         else
           {
            //--- Total trend over the segment = shift x 5 x avgBody x sqrt(len), i.e. about shift x 4 x the
            //    segment's own random-walk volatility. A per-bar drift that ignores the length compounds with
            //    it: 0.5 x avgBody per bar over ~3800 M15 bars took gold from 4031 to 580.
            double len   =MathMax(1.0,(double)(segEnd[s]-segStart[s]+1));
            double perBar=cfg.regimeDriftShift*5.0*m_meanAbsBody/MathSqrt(len);
            segDrift[s]=(segLabel[s]=="TREND_UP" ? perBar : -perBar);
           }
      for(int i=segStart[s];i<=segEnd[s];i++)
         segOf[i]=s;
     }
  }

//+------------------------------------------------------------------+
//| role: 0 normal, 1 main shock, 2 aftermath                        |
//+------------------------------------------------------------------+
void CSingleWorldGenerator::ScheduleSwans(const SWGenConfig &cfg,const int n,int &role[],int &epOf[],
      int &afterIdx[],int &swanBar[],int &swanDir[])
  {
   ArrayResize(role,n);
   ArrayResize(epOf,n);
   ArrayResize(afterIdx,n);
   ArrayInitialize(role,0);
   ArrayInitialize(epOf,0);
   ArrayInitialize(afterIdx,0);
   ArrayResize(swanBar,0);
   ArrayResize(swanDir,0);
   m_swansPlaced=0;
   if(!cfg.swans || cfg.swanCount<=0)
      return;

   int A     =MathMax(0,cfg.swanAftermath);
   int warm  =MathMin(20,n/10);
   int usable=n-A-1-warm;
   if(usable<=0)
      return;
//--- each slot must be wide enough that shocks placed at 20%..80% of their slots never overlap
   int maxCnt=(int)(usable/(2.5*(A+2)));
   int cnt   =MathMin(cfg.swanCount,maxCnt);
   if(cnt<cfg.swanCount)
      PrintFormat("SingleWorld: only %d of %d black swans fit into %d bars with a %d-bar aftermath window",
                  cnt,cfg.swanCount,n,A);
   if(cnt<=0)
      return;
   ArrayResize(swanBar,cnt);
   ArrayResize(swanDir,cnt);
   double slot=usable/(double)cnt;
   for(int e=0;e<cnt;e++)
     {
      int b=warm+(int)(e*slot+slot*(0.2+0.6*m_rng.Uniform()));
      b=(int)Clamp(b,warm,n-A-1);
      swanBar[e]=b;
      swanDir[e]=(m_rng.Chance(0.65) ? -1 : 1);   // crashes are more common than melt-ups
      role[b]=1;
      epOf[b]=e+1;
      for(int j=1;j<=A && b+j<n;j++)
         if(role[b+j]==0)
           {
            role[b+j]=2;
            epOf[b+j]=e+1;
            afterIdx[b+j]=j;
           }
     }
   m_swansPlaced=cnt;
  }

//+------------------------------------------------------------------+
bool CSingleWorldGenerator::Build(const SWGenConfig &cfg,MqlRates &rates[],SWEvent &events[])
  {
   m_err="";
   ArrayResize(rates,0);
   ArrayResize(events,0);

//--- seed
   ulong seed=cfg.seed;
   if(seed==0)
     {
      seed=(ulong)GetMicrosecondCount()^((ulong)TimeLocal()<<20)^(GetTickCount64()<<40);
      if(seed==0)
         seed=1;
     }
   m_seedUsed=seed;
   m_rng.Seed(seed);

//--- load source history (skip the forming bar)
   int want=MathMax(cfg.lookbackBars,50)+1;
   datetime t[];
   double   o[],h[],l[],c[];
   long     tv[];
   int      sp[];
   ResetLastError();
   int got=CopyTime(cfg.sourceSymbol,cfg.timeframe,1,want,t);
   if(got<51)
     {
      m_err=StringFormat("not enough history on %s %s: got %d bars (error %d). Scroll the chart back / wait for download.",
                         cfg.sourceSymbol,EnumToString(cfg.timeframe),got,GetLastError());
      return(false);
     }
   if(CopyOpen(cfg.sourceSymbol,cfg.timeframe,1,got,o)!=got ||
      CopyHigh(cfg.sourceSymbol,cfg.timeframe,1,got,h)!=got ||
      CopyLow(cfg.sourceSymbol,cfg.timeframe,1,got,l)!=got ||
      CopyClose(cfg.sourceSymbol,cfg.timeframe,1,got,c)!=got)
     {
      m_err=StringFormat("CopyOpen/High/Low/Close failed (error %d)",GetLastError());
      return(false);
     }
   bool haveVol=(CopyTickVolume(cfg.sourceSymbol,cfg.timeframe,1,got,tv)==got);
   bool haveSp =(CopySpread(cfg.sourceSymbol,cfg.timeframe,1,got,sp)==got);
//--- broken quotes: a broker's history can hold a bar with an absurd spread (seen: 362320 points on gold, typical 6).
//    Copied into the world it triggered every buy stop at once and showed up as a 39% equity drawdown the EA never
//    caused. Only impossible values go (over 1% of the price AND over 50x the typical spread); wide ones stay.
   if(haveSp)
     {
      int srt[];
      ArrayResize(srt,got);
      for(int i=0;i<got;i++)
         srt[i]=sp[i];
      ArraySort(srt);
      int    typical=srt[got/2];
      double spPoint=(cfg.point>0 ? cfg.point : MathPow(10,-cfg.digits));
      int    fixedSp=0;
      for(int i=0;i<got;i++)
         if(sp[i]<0 || (sp[i]*spPoint>0.01*c[i] && sp[i]>50.0*typical))
           {
            sp[i]=typical;
            fixedSp++;
           }
      if(fixedSp>0)
         PrintFormat("SingleWorld: %d source bar(s) had a broken spread and got the typical one (%d points) instead.",
                     fixedSp,typical);
     }

//--- extract log-space bar shapes
   int n=got-1;
   SWShape src[];
   ArrayResize(src,n);
   double sumAbsBody=0.0,sumRange=0.0;
   for(int i=1;i<got;i++)
     {
      SWShape s;
      s.gap=s.body=s.up=s.dn=0.0;
      s.vol   =(haveVol ? tv[i] : 1);
      s.spread=(haveSp ? sp[i] : 0);
      if(o[i]>0 && h[i]>0 && l[i]>0 && c[i]>0 && c[i-1]>0)
        {
         double mx=MathMax(o[i],c[i]),mn=MathMin(o[i],c[i]);
         s.gap =MathLog(o[i]/c[i-1]);
         s.body=MathLog(c[i]/o[i]);
         s.up  =MathMax(0.0,MathLog(MathMax(h[i],mx)/mx));
         s.dn  =MathMax(0.0,MathLog(mn/MathMin(l[i],mn)));
        }
      src[i-1]=s;
      sumAbsBody+=MathAbs(s.body);
      sumRange  +=MathAbs(s.body)+s.up+s.dn;
     }
   m_meanAbsBody=MathMax(sumAbsBody/n,1e-7);
   m_meanRange  =MathMax(sumRange/n,1e-7);

//--- base perturbation
   SWShape w[];
   Perturb(cfg,src,w);

//--- regimes and swans
   int    segStart[],segEnd[],segOf[];
   string segLabel[];
   double segVol[],segDrift[];
   BuildRegimes(cfg,n,segStart,segEnd,segLabel,segVol,segDrift,segOf);
   int role[],epOf[],afterIdx[],swanBar[],swanDir[];
   ScheduleSwans(cfg,n,role,epOf,afterIdx,swanBar,swanDir);
   int cntSwan=ArraySize(swanBar);
   double swanIntensity[];
   ArrayResize(swanIntensity,cntSwan);
   ArrayInitialize(swanIntensity,0.0);

   int    secBar[],secEp[];
   string secType[];
   double secInt[];

//--- sequential reconstruction from the anchor price
   int    barSec=PeriodSeconds(cfg.timeframe);
   double pt    =(cfg.point>0 ? cfg.point : MathPow(10,-cfg.digits));
   double prevC =NormalizeDouble(c[0],cfg.digits);
   double shockMult=MathMax(cfg.swanMult,1.0);
   int    curSeg=-2;
   double lnSegAnchor=MathLog(prevC);
   ArrayResize(rates,n);

   for(int i=0;i<n;i++)
     {
      SWShape s=w[i];
      int sg=segOf[i];
      if(sg!=curSeg)
        {
         curSeg=sg;
         lnSegAnchor=MathLog(prevC);
        }
      //--- regime effect (main shock bars are fully replaced below)
      if(sg>=0 && role[i]!=1)
        {
         Scale(s,segVol[sg]);
         s.body+=segDrift[sg];
         if(segLabel[sg]=="QUIET_RANGE")
            s.body-=0.10*(MathLog(prevC)-lnSegAnchor);   // pull back toward the range centre
        }
      //--- black swan main shock
      if(role[i]==1)
        {
         int    e   =epOf[i]-1;
         double dir =swanDir[e];
         double mag =shockMult*m_meanRange*(0.85+0.5*m_rng.Uniform());
         double gfr =0.35*m_rng.Uniform();
         s.gap =dir*mag*gfr;
         s.body=dir*mag*(1.0-gfr);
         double tail=0.30*mag*m_rng.Uniform();
         double opp =0.15*m_meanRange*m_rng.Uniform();
         s.dn=(dir<0 ? tail : opp);
         s.up=(dir<0 ? opp : tail);
         s.vol=(long)MathMax(1.0,s.vol*shockMult*2.0);
        }
      //--- aftermath: decaying volatility, optional secondary spike / gap
      else
         if(role[i]==2)
           {
            int    e=epOf[i]-1;
            double f=1.0+(shockMult-1.0)*0.5*MathExp(-0.5*(afterIdx[i]-1));
            Scale(s,f);
            s.vol=(long)MathMax(1.0,s.vol*f);
            if(m_rng.Chance(cfg.swanSpikeProb))
              {
               string typ;
               if(m_rng.Chance(0.5))
                 {
                  typ="SECONDARY_REVERSAL";
                  s.body=-swanDir[e]*shockMult*0.6*m_meanRange*(0.7+0.6*m_rng.Uniform());
                  s.up+=0.2*MathAbs(s.body);
                  s.dn+=0.2*MathAbs(s.body);
                 }
               else
                 {
                  typ="SECONDARY_GAP";
                  double sg2=(m_rng.Chance(0.5) ? 1.0 : -1.0);
                  s.gap=sg2*shockMult*0.5*m_meanRange*(0.7+0.6*m_rng.Uniform());
                 }
               int m=ArraySize(secBar);
               ArrayResize(secBar,m+1);
               ArrayResize(secEp,m+1);
               ArrayResize(secType,m+1);
               ArrayResize(secInt,m+1);
               secBar[m]=i;
               secEp[m]=e+1;
               secType[m]=typ;
               secInt[m]=(MathAbs(s.gap)+MathAbs(s.body)+s.up+s.dn)/m_meanRange;
              }
           }
      //--- safety clamps (max 40% per component)
      s.gap =Clamp(s.gap,-0.4,0.4);
      s.body=Clamp(s.body,-0.4,0.4);
      s.up  =Clamp(s.up,0.0,0.4);
      s.dn  =Clamp(s.dn,0.0,0.4);

      //--- rebuild OHLC with guaranteed geometry
      double op=prevC*MathExp(s.gap);
      double cl=op*MathExp(s.body);
      double hi=MathMax(op,cl)*MathExp(s.up);
      double lo=MathMin(op,cl)*MathExp(-s.dn);
      op=NormalizeDouble(MathMax(op,pt),cfg.digits);
      cl=NormalizeDouble(MathMax(cl,pt),cfg.digits);
      hi=NormalizeDouble(MathMax(hi,MathMax(op,cl)),cfg.digits);
      lo=NormalizeDouble(MathMin(lo,MathMin(op,cl)),cfg.digits);
      if(lo<pt)
         lo=pt;
      if(hi<MathMax(op,cl))
         hi=MathMax(op,cl);
      if(lo>MathMin(op,cl))
         lo=MathMin(op,cl);

      rates[i].time       =t[i+1];
      rates[i].open       =op;
      rates[i].high       =hi;
      rates[i].low        =lo;
      rates[i].close      =cl;
      rates[i].tick_volume=MathMax(s.vol,1);
      rates[i].spread     =s.spread;
      rates[i].real_volume=0;

      if(role[i]==1)
         swanIntensity[epOf[i]-1]=(MathAbs(MathLog(op/prevC))+MathLog(hi/lo))/m_meanRange;
      prevC=cl;
     }

//--- event rows: regimes
   int A=MathMax(0,cfg.swanAftermath);
   for(int sgi=0;sgi<ArraySize(segStart);sgi++)
     {
      SWEvent e;
      e.barIndex   =segStart[sgi];
      e.time       =rates[segStart[sgi]].time;
      e.eventType  =SW_EVT_REGIME;
      e.regimeLabel=segLabel[sgi];
      e.intensity  =segVol[sgi];
      e.endBarIndex=segEnd[sgi];
      e.endTime    =(datetime)(rates[segEnd[sgi]].time+barSec);
      e.episodeId  =0;
      e.detail     =StringFormat("vol_x%.2f_drift_%+.2f_avgBody",segVol[sgi],segDrift[sgi]/m_meanAbsBody);
      e.barSeconds =barSec;
      e.windowHigh =rates[segStart[sgi]].high;
      e.windowLow  =rates[segStart[sgi]].low;
      for(int i=segStart[sgi];i<=segEnd[sgi];i++)
        {
         e.windowHigh=MathMax(e.windowHigh,rates[i].high);
         e.windowLow =MathMin(e.windowLow,rates[i].low);
        }
      int m=ArraySize(events);
      ArrayResize(events,m+1);
      events[m]=e;
     }
//--- event rows: main shocks
   for(int k=0;k<cntSwan;k++)
     {
      int b=swanBar[k];
      SWEvent e;
      e.barIndex   =b;
      e.time       =rates[b].time;
      e.eventType  =SW_EVT_SWAN;
      e.regimeLabel=(segOf[b]>=0 ? segLabel[segOf[b]] : "BASELINE");
      e.intensity  =swanIntensity[k];
      e.endBarIndex=MathMin(n-1,b+A);
      e.endTime    =(datetime)(rates[e.endBarIndex].time+barSec);
      e.episodeId  =k+1;
      e.detail     =(swanDir[k]<0 ? "MAIN_SHOCK_DOWN" : "MAIN_SHOCK_UP");
      e.barSeconds =barSec;
      e.windowHigh =rates[b].high;
      e.windowLow  =rates[b].low;
      int m=ArraySize(events);
      ArrayResize(events,m+1);
      events[m]=e;
     }
//--- event rows: secondary spikes / gaps
   for(int k=0;k<ArraySize(secBar);k++)
     {
      int b=secBar[k];
      SWEvent e;
      e.barIndex   =b;
      e.time       =rates[b].time;
      e.eventType  =SW_EVT_SWAN;
      e.regimeLabel=(segOf[b]>=0 ? segLabel[segOf[b]] : "BASELINE");
      e.intensity  =secInt[k];
      e.endBarIndex=b;
      e.endTime    =(datetime)(rates[b].time+barSec);
      e.episodeId  =secEp[k];
      e.detail     =secType[k];
      e.barSeconds =barSec;
      e.windowHigh =rates[b].high;
      e.windowLow  =rates[b].low;
      int m=ArraySize(events);
      ArrayResize(events,m+1);
      events[m]=e;
     }
//--- chronological order (stable: regime rows stay ahead of swans on the same bar)
   int ne=ArraySize(events);
   for(int i=1;i<ne;i++)
     {
      SWEvent key=events[i];
      int j=i-1;
      while(j>=0 && events[j].barIndex>key.barIndex)
        {
         events[j+1]=events[j];
         j--;
        }
      events[j+1]=key;
     }
   return(true);
  }

//+------------------------------------------------------------------+
//| One parent bar -> m sub-bars (Brownian bridge through O,ext1,    |
//| ext2,C). Aggregate of the sub-bars == parent OHLC exactly.       |
//+------------------------------------------------------------------+
void CSingleWorldGenerator::SubPath(const MqlRates &p,const int m,const int stepSec,const int digits,const double pt,
                                    MqlRates &out[],int &w)
  {
   double O=p.open,H=p.high,L=p.low,C=p.close;
   long   vol=MathMax(1,p.tick_volume/m);
   if(m<=1 || H-L<pt*0.5)
     {
      for(int j=0;j<m;j++)
        {
         out[w]=p;
         out[w].time=(datetime)(p.time+j*stepSec);
         if(j>0)
            out[w].open=out[w].high=out[w].low=out[w].close=C;
         out[w].tick_volume=vol;
         w++;
        }
      return;
     }
//--- anchor prices at sub-bar boundaries 0..m
   double P[];
   ArrayResize(P,m+1);
   P[0]=O;
   P[m]=C;
   double sigma=(H-L)/MathSqrt((double)m)*0.5;
   bool lowFirst=(C>=O ? m_rng.Chance(0.6) : m_rng.Chance(0.4));
   double e1=(lowFirst ? L : H),e2=(lowFirst ? H : L);
   int ka[4];
   int na=0;
   ka[na++]=0;
   if(m>=3)
     {
      int kA=1+m_rng.Int(m-2);               // 1..m-2
      int kB=kA+1+m_rng.Int(m-1-kA);         // kA+1..m-1
      P[kA]=e1;
      P[kB]=e2;
      ka[na++]=kA;
      ka[na++]=kB;
     }
   else
      P[1]=L+(H-L)*m_rng.Uniform();          // m==2
   ka[na++]=m;
//--- Brownian bridges between consecutive anchors
   for(int s=0;s<na-1;s++)
     {
      int a=ka[s],b=ka[s+1];
      for(int j=a+1;j<b;j++)
        {
         double x=P[j-1]+(P[b]-P[j-1])/(b-j+1)+sigma*MathSqrt((double)(b-j)/(b-j+1))*m_rng.Normal();
         P[j]=Clamp(x,L,H);
        }
     }
//--- sub-bars
   int    first=w;
   int    iHi=first,iLo=first;
   for(int j=0;j<m;j++)
     {
      double o=NormalizeDouble(P[j],digits);
      double c=NormalizeDouble(P[j+1],digits);
      double hi=NormalizeDouble(Clamp(MathMax(o,c)+MathAbs(m_rng.Normal())*sigma*0.3,L,H),digits);
      double lo=NormalizeDouble(Clamp(MathMin(o,c)-MathAbs(m_rng.Normal())*sigma*0.3,L,H),digits);
      hi=MathMax(hi,MathMax(o,c));
      lo=MathMin(lo,MathMin(o,c));
      out[w].time       =(datetime)(p.time+j*stepSec);
      out[w].open       =o;
      out[w].high       =hi;
      out[w].low        =lo;
      out[w].close      =c;
      out[w].tick_volume=vol;
      out[w].spread     =p.spread;
      out[w].real_volume=0;
      if(hi>out[iHi].high)
         iHi=w;
      if(lo<out[iLo].low)
         iLo=w;
      w++;
     }
//--- force exact parent aggregate
   out[first].open=O;
   out[w-1].close=C;
   out[iHi].high=H;
   out[iLo].low=L;
   out[first].high=MathMax(out[first].high,O);
   out[first].low =MathMin(out[first].low,O);
   out[w-1].high  =MathMax(out[w-1].high,C);
   out[w-1].low   =MathMin(out[w-1].low,C);
  }

//+------------------------------------------------------------------+
int CSingleWorldGenerator::ExpandToM1(const MqlRates &parent[],const int barSeconds,const int digits,const double point,
                                      MqlRates &m1[],int &stepMinutes)
  {
   int n=ArraySize(parent);
   ArrayResize(m1,0);
   stepMinutes=1;
   if(n==0)
      return(0);
   double pt=(point>0 ? point : MathPow(10,-digits));
//--- minutes per parent (bounded by the next parent's open time, e.g. session breaks)
   int mins[];
   ArrayResize(mins,n);
   long total=0;
   for(int i=0;i<n;i++)
     {
      int sec=barSeconds;
      if(i<n-1)
         sec=(int)MathMin((long)barSeconds,(long)(parent[i+1].time-parent[i].time));
      mins[i]=MathMax(1,sec/60);
      total+=mins[i];
     }
//--- keep memory sane on very high timeframes: thin to every k-th minute
   const long maxBars=3000000;
   if(total>maxBars)
      stepMinutes=(int)MathCeil((double)total/maxBars);
   long cap=0;
   for(int i=0;i<n;i++)
      cap+=MathMax(1,mins[i]/stepMinutes);
   ArrayResize(m1,(int)cap);
   int w=0;
   for(int i=0;i<n;i++)
      SubPath(parent[i],MathMax(1,mins[i]/stepMinutes),stepMinutes*60,digits,pt,m1,w);
   ArrayResize(m1,w);
   return(w);
  }

#endif // SINGLEWORLD_GENERATOR_MQH
//+------------------------------------------------------------------+
