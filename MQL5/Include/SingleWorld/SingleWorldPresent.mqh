//+------------------------------------------------------------------+
//|                                           SingleWorldPresent.mqh |
//|  One-page decision report.                                       |
//|                                                                  |
//|  Drawn on a fixed 1280x854 master canvas (also what is saved as  |
//|  MQL5\Files\SingleWorld_Report.bmp). The chart shows a copy      |
//|  box-scaled down to fit the report window, so nothing is clipped |
//|  when the window is smaller; Refit() rescales after a resize.    |
//|                                                                  |
//|  Layout: header | DECISION banner | RISK | EDGE | balance chart  |
//|  | profit by regime | shocks line | WHY | NOTICE | footer.        |
//|  Colours: red = fail/loss, green = pass/profit, amber =           |
//|  conditional, grey = not applicable / untradable.                |
//|  Text is never cut mid-word and never gets "...": it shrinks its |
//|  font, then wraps or drops whole trailing words.                 |
//+------------------------------------------------------------------+
#ifndef SINGLEWORLD_PRESENT_MQH
#define SINGLEWORLD_PRESENT_MQH

#include <Canvas\Canvas.mqh>
#include "SingleWorldBuild.mqh"
#include "SingleWorldEvaluator.mqh"

#define RV_W          1280
#define RV_H          854
#define RV_M          28
#define RV_IMAGE_FILE "SingleWorld_Report.bmp"
#define RV_OBJ        "SWREPORT_Page"
#define RV_MASTER     "SWREPORT_Master"
#define RV_FONT       "Segoe UI"

#define RV_NAVY    C'22,43,72'
#define RV_INK     C'33,37,41'
#define RV_MUTED   C'108,117,125'
#define RV_LINE    C'222,226,230'
#define RV_TILE    C'246,247,249'
#define RV_PASS    C'25,135,84'
#define RV_FAIL    C'200,35,51'
#define RV_AMBER   C'214,130,0'
#define RV_GREY    C'150,155,160'

//+------------------------------------------------------------------+
class CSWReportView
  {
private:
   CCanvas           m_c;          // master page, fixed RV_W x RV_H
   CCanvas           m_v;          // what the chart shows (scaled copy)
   long              m_chart;
   bool              m_ready;
   int               m_vw,m_vh;    // current display size

   uint              A(const color c) { return(ColorToARGB(c,255)); }
   color             Mix(const color c,const color with,const double t);
   void              Font(const int pt,const bool bold) { m_c.FontSet(RV_FONT,-pt*10,(bold ? FW_BOLD : FW_NORMAL)); }
   void              Text(const int x,const int y,const string s,const color c,const int pt,const bool bold,
                          const uint align=0);
   int               FitText(const int x,const int y,const string s,const color c,const int pt,const bool bold,
                             const int maxW,const uint align=0);
   string            DropWords(const string s,const int maxW);
   int               Wrapped(const int x,int y,const string s,const color c,const int pt,const bool bold,
                             const int maxW,const int lh,const int maxLines);
   void              Box(const int x1,const int y1,const int x2,const int y2,const color fill,const color border);
   int               Badge(const int xRight,const int y,const string s,const color c,const int maxW);
   string            Short(const string label);
   string            ProfileLabel(const string name) { return(name=="Custom" ? "CUSTOM (user-set)" : name); }
   color             RegimeTint(const string label);
   color             DecisionColor(const string d);
   string            Money(const double v) { return(SW_Money(v)); }   // thousands separators
   void              DrawHeader(CSWVerdict *v,const SWBuildResult &st);
   void              DrawBanner(CSWVerdict *v);
   void              DrawRisk(CSWVerdict *v,const int x1,const int y1,const int x2,const int y2);
   void              PanelHead(const int x1,const int y1,const int x2,const int y2,const string title,const string sub,
                               const string badge,const color badgeC,const string valHead,const int cVal);
   void              PanelRow(const int x1,const int x2,const int top,const int h,const int cVal,const string name,
                              const string val,const color valC,const string lim,const bool last);
   void              PanelBench(const int x1,const int x2,const int y2,const string name,const string side);
   void              DrawEdge(CSWVerdict *v,const int x1,const int y1,const int x2,const int y2);
   void              DrawEquity(CSWVerdict *v,const int x1,const int y1,const int x2,const int y2);
   void              DrawRegimes(CSWVerdict *v,const int x1,const int y1,const int x2,const int y2);
   void              DrawShocks(CSWVerdict *v,const int y1,const int y2);
   void              DrawWhy(CSWVerdict *v,const int x1,const int y1,const int x2,const int y2);
   void              DrawNotice(CSWVerdict *v,const SWBuildResult &st,const int x1,const int y1,const int x2,const int y2);
   bool              Present(void);
public:
                     CSWReportView(void) : m_chart(0),m_ready(false),m_vw(0),m_vh(0) {}
                    ~CSWReportView(void) { m_v.Destroy(); m_c.Destroy(); }
   bool              Render(CSWVerdict *v,const SWBuildResult &st,const string chartSymbol,const ENUM_TIMEFRAMES tf,string &err);
   bool              Save(string &path);
   void              Refit(void);
   bool              Close(void)
     {
      bool wasOpen=(m_chart!=0 && ChartSymbol(m_chart)!="");
      m_v.Destroy();
      m_c.Destroy();
      m_ready=false;
      m_vw=0;
      m_vh=0;
      if(wasOpen)
         ChartClose(m_chart);
      m_chart=0;
      return(wasOpen);
     }
  };

//+------------------------------------------------------------------+
color CSWReportView::Mix(const color c,const color with,const double t)
  {
   int r1=(int)(c&0xFF),g1=(int)((c>>8)&0xFF),b1=(int)((c>>16)&0xFF);
   int r2=(int)(with&0xFF),g2=(int)((with>>8)&0xFF),b2=(int)((with>>16)&0xFF);
   int r=(int)MathRound(r1+(r2-r1)*t),g=(int)MathRound(g1+(g2-g1)*t),b=(int)MathRound(b1+(b2-b1)*t);
   return((color)(r|(g<<8)|(b<<16)));
  }

void CSWReportView::Text(const int x,const int y,const string s,const color c,const int pt,const bool bold,const uint align)
  {
   Font(pt,bold);
   m_c.TextOut(x,y,s,A(c),(align==0 ? TA_LEFT|TA_TOP : align));
  }

//--- drop whole trailing words (current font) until it fits; never cuts a word, never adds "..."
string CSWReportView::DropWords(const string s,const int maxW)
  {
   if(m_c.TextWidth(s)<=maxW)
      return(s);
   string words[];
   int n=StringSplit(s,' ',words);
   string out="";
   for(int i=0;i<n;i++)
     {
      string trial=(out=="" ? words[i] : out+" "+words[i]);
      if(m_c.TextWidth(trial)>maxW)
         break;
      out=trial;
     }
   if(StringLen(out)>0)
     {
      ushort last=StringGetCharacter(out,StringLen(out)-1);
      if(last==',' || last==';' || last==':' || last=='|')
         out=StringSubstr(out,0,StringLen(out)-1);
     }
   return(out);
  }

//--- one line: shrink the font (down to 8 pt) before dropping words. Returns the size used.
int CSWReportView::FitText(const int x,const int y,const string s,const color c,const int pt,const bool bold,
                           const int maxW,const uint align)
  {
   int size=pt;
   Font(size,bold);
   while(size>8 && m_c.TextWidth(s)>maxW)
     {
      size--;
      Font(size,bold);
     }
   m_c.TextOut(x,y,DropWords(s,maxW),A(c),(align==0 ? TA_LEFT|TA_TOP : align));
   return(size);
  }

//--- word-wrap by pixel width; returns the y after the last line
int CSWReportView::Wrapped(const int x,int y,const string s,const color c,const int pt,const bool bold,
                           const int maxW,const int lh,const int maxLines)
  {
   Font(pt,bold);
   string words[];
   int nw=StringSplit(s,' ',words);
   string line="";
   int lines=0;
   for(int i=0;i<nw;i++)
     {
      string trial=(line=="" ? words[i] : line+" "+words[i]);
      if(m_c.TextWidth(trial)<=maxW || line=="")
         line=trial;
      else
        {
         if(lines==maxLines-1)
            break;                                   // the rest would not fit: stop at a word boundary
         m_c.TextOut(x,y,line,A(c),TA_LEFT|TA_TOP);
         y+=lh;
         lines++;
         line=words[i];
        }
     }
   if(line!="")
     {
      m_c.TextOut(x,y,DropWords(line,maxW),A(c),TA_LEFT|TA_TOP);
      y+=lh;
     }
   return(y);
  }

void CSWReportView::Box(const int x1,const int y1,const int x2,const int y2,const color fill,const color border)
  {
   m_c.FillRectangle(x1,y1,x2,y2,A(fill));
   m_c.Rectangle(x1,y1,x2,y2,A(border));
  }

//--- coloured pill, right-aligned at xRight; shrinks to fit maxW. Returns its width.
int CSWReportView::Badge(const int xRight,const int y,const string s,const color c,const int maxW)
  {
   int size=10;
   Font(size,true);
   while(size>7 && m_c.TextWidth(s)+20>maxW)
     {
      size--;
      Font(size,true);
     }
   int w=MathMin(maxW,m_c.TextWidth(s)+20);
   m_c.FillRectangle(xRight-w,y,xRight,y+22,A(c));
   m_c.TextOut(xRight-w/2,y+11,DropWords(s,w-12),A(clrWhite),TA_CENTER|TA_VCENTER);
   return(w);
  }

string CSWReportView::Short(const string label)
  {
   string s=label;
   StringReplace(s,"_"," ");
   return(s);
  }

//--- regime swatches: the same colours as the balance-chart shading and the world chart markers
color CSWReportView::RegimeTint(const string label)
  {
   return(SW_RegimeColor(label));
  }

color CSWReportView::DecisionColor(const string d)
  {
   if(d==SW_V_ROBUST)
      return(RV_PASS);
   if(d==SW_V_RISK)
      return(RV_AMBER);
   if(d==SW_V_NOEDGE)
      return(RV_FAIL);
   return(RV_GREY);
  }

//+------------------------------------------------------------------+
void CSWReportView::DrawHeader(CSWVerdict *v,const SWBuildResult &st)
  {
   m_c.FillRectangle(0,0,RV_W-1,67,A(RV_NAVY));
   Text(RV_M,10,"STRESS TEST REPORT",clrWhite,20,true);
   Text(RV_W-RV_M,12,"SingleWorld Lab v"+SW_LAB_VERSION,C'170,190,215',11,true,TA_RIGHT|TA_TOP);
   Text(RV_W-RV_M,34,TimeToString(TimeLocal(),TIME_DATE|TIME_MINUTES),C'170,190,215',10,false,TA_RIGHT|TA_TOP);
   string sub=(v.expert!="" ? v.expert : "Expert Advisor")+"  |  "+v.symbol;
   if(st.ok)
      sub+=" "+SW_TfName(st.timeframe);
   if(v.worldFrom>0 && v.worldTo>v.worldFrom)
      sub+=StringFormat("  |  %d days tested",(int)MathRound((double)(v.worldTo-v.worldFrom)/86400.0));
   sub+=StringFormat("  |  %d trades  |  deposit %.0f",v.trades,v.deposit);
   if(st.ok && st.seed!=0)
      sub+=StringFormat("  |  seed %I64u",st.seed);
   FitText(RV_M,42,sub,C'215,225,238',11,false,RV_W-2*RV_M-190);
  }

//+------------------------------------------------------------------+
void CSWReportView::DrawBanner(CSWVerdict *v)
  {
   int y1=76,y2=130;
   string d=(v.decision=="" ? "NO DECISION" : v.decision);
   color dc=DecisionColor(v.decision);
   m_c.FillRectangle(RV_M,y1,RV_W-RV_M,y2,A(dc));
//--- the verdict only, centred (alone at the left it left the bar's right side empty). The explanation lives in
//    WHY, the dashboard and the text report (takeaway / decisionWhy are still filled).
   Font(22,true);
   m_c.TextOut(RV_W/2,(y1+y2)/2,d,A(clrWhite),TA_CENTER|TA_VCENTER);
  }

//+------------------------------------------------------------------+
//| RISK and EDGE share ONE layout so they read the same: title +    |
//| badge, one subtitle line, column headers, rows of equal height   |
//| with a divider under each, and "Benchmarks: ..." bottom-right.   |
//+------------------------------------------------------------------+
#define RV_PANEL_HEAD   56   // column headers, from the panel top
#define RV_PANEL_TOP    78   // first row, from the panel top
#define RV_PANEL_FOOT   26   // reserved at the bottom for the benchmark line
#define RV_ROW_MAX      36   // tallest row

void CSWReportView::PanelHead(const int x1,const int y1,const int x2,const int y2,const string title,const string sub,
                              const string badge,const color badgeC,const string valHead,const int cVal)
  {
   Box(x1,y1,x2,y2,RV_TILE,RV_LINE);
   Text(x1+14,y1+10,title,RV_NAVY,13,true);
   Badge(x2-14,y1+10,badge,badgeC,200);
   FitText(x1+14,y1+34,sub,RV_MUTED,9,false,x2-x1-28);
   int hy=y1+RV_PANEL_HEAD;
   Text(cVal,hy,valHead,RV_MUTED,8,true,TA_RIGHT|TA_TOP);
   Text(x2-14,hy,"BENCHMARK",RV_MUTED,8,true,TA_RIGHT|TA_TOP);
   m_c.Line(x1+14,hy+16,x2-14,hy+16,A(RV_LINE));
  }

//--- one metric row, vertically centred in [top, top+h); divider underneath unless it is the last row
void CSWReportView::PanelRow(const int x1,const int x2,const int top,const int h,const int cVal,const string name,
                             const string val,const color valC,const string lim,const bool last)
  {
   int mid=top+h/2;
   int cName=x1+14,cLim=x2-14;
   FitText(cName,mid,name,RV_INK,11,false,cVal-cName-130,TA_LEFT|TA_VCENTER);
   FitText(cVal,mid,val,valC,12,true,124,TA_RIGHT|TA_VCENTER);
   m_c.Line(cVal+14,mid-8,cVal+14,mid+8,A(RV_LINE));
   FitText(cLim,mid,lim,RV_MUTED,11,false,cLim-cVal-30,TA_RIGHT|TA_VCENTER);
   if(!last)
      m_c.Line(x1+14,top+h,x2-14,top+h,A(Mix(RV_LINE,clrWhite,0.4)));
  }

//--- "Benchmarks: <profile> ... profile." in the panel's bottom-right corner (Custom flagged amber/bold)
void CSWReportView::PanelBench(const int x1,const int x2,const int y2,const string name,const string side)
  {
   bool custom=(name=="Custom");
   FitText(x2-14,y2-8,"Benchmarks: "+ProfileLabel(name)+" "+side+" profile.",(custom ? RV_AMBER : RV_MUTED),8,custom,
           x2-x1-28,TA_RIGHT|TA_BOTTOM);
  }

//+------------------------------------------------------------------+
//| RISK: as tested only (the rescale feeds WHY and the text report) |
//+------------------------------------------------------------------+
void CSWReportView::DrawRisk(CSWVerdict *v,const int x1,const int y1,const int x2,const int y2)
  {
   int cVal=x1+330;
   PanelHead(x1,y1,x2,y2,"RISK","Depends on lot size.",(v.riskPassAt[0] ? "PASS" : "FAIL"),
             (v.riskPassAt[0] ? RV_PASS : RV_FAIL),"AS TESTED",cVal);
   string name[SW_RISK_ROWS]={"Loss per trade","Closed drawdown","Worst trade","Open risk","Floating drawdown"};
   double lim[SW_RISK_ROWS];
   lim[0]=v.lim.risk;
   lim[1]=v.lim.dd;
   lim[2]=v.lim.worst;
   lim[3]=v.lim.open;
   lim[4]=v.lim.dd;
   int order[SW_RISK_ROWS]={0,1,4,2,3};      // floating drawdown right under the closed one
   int top=y1+RV_PANEL_TOP;
   int rowH=MathMin(RV_ROW_MAX,(y2-RV_PANEL_FOOT-top)/(SW_RISK_ROWS+1));
   for(int i=0;i<SW_RISK_ROWS;i++)
     {
      int    r=order[i];
      bool   unknown=((r==4 && !v.eqKnown) || (r==3 && !v.slKnown));
      string val=(unknown ? "not in report" : SW_BalPct(v.rk[r][0]));
      string bench=StringFormat("max %.0f%%",lim[r]);
      if(r==3 && v.noStop>0)                 // no stop = no limit to the loss: say on how many trades
        {
         val="no stop loss";
         bench=StringFormat("on %d of %d trades",v.noStop,v.trades);
        }
      color  vc=(unknown ? RV_GREY : (v.rkPass[r][0] ? RV_PASS : RV_FAIL));
      PanelRow(x1,x2,top+i*rowH,rowH,cVal,name[r],val,vc,bench,false);
     }
//--- information only: neutral colour, because green means a benchmark was passed
   PanelRow(x1,x2,top+SW_RISK_ROWS*rowH,rowH,cVal,"Losses in a row",IntegerToString(v.lossStreak),RV_INK,"no limit",true);
   PanelBench(x1,x2,y2,v.lim.riskName,"risk");
  }

//+------------------------------------------------------------------+
//| EDGE: lot-size independent, every value next to its limit        |
//+------------------------------------------------------------------+
void CSWReportView::DrawEdge(CSWVerdict *v,const int x1,const int y1,const int x2,const int y2)
  {
   bool notProven=false;
   for(int i=0;i<SW_EDGE_ROWS;i++)
      if(v.edState[i]==-1)
         notProven=true;
   string bt=(v.edgePass ? "PASS" : (notProven ? "NOT PROVEN" : "FAIL"));
   int cVal=x1+330;
   PanelHead(x1,y1,x2,y2,"EDGE","Does the EA have a statistical advantage?",bt,
             (v.edgePass ? RV_PASS : (notProven ? RV_GREY : RV_FAIL)),"RESULT",cVal);
//--- the edge note (what the payoff would have to become) gets 2 lines under the rows when the edge failed
   int noteH=(v.edgeAction!="" ? 2*12+6 : 0);
   int top=y1+RV_PANEL_TOP;
   int rowH=MathMin(RV_ROW_MAX,(y2-RV_PANEL_FOOT-noteH-top)/(SW_EDGE_ROWS+1));
   for(int i=0;i<SW_EDGE_ROWS;i++)
     {
      color vc=(v.edState[i]==1 ? RV_PASS : (v.edState[i]==0 ? RV_FAIL : RV_GREY));
      PanelRow(x1,x2,top+i*rowH,rowH,cVal,v.edName[i],v.edValue[i],vc,v.edLimit[i],false);
     }
//--- extra cost: an estimate outside the verdict, so never green or red (amber = the edge would be gone)
   PanelRow(x1,x2,top+SW_EDGE_ROWS*rowH,rowH,cVal,v.frName,v.frValue,
            (v.frState==0 ? RV_AMBER : (v.frValue=="n/a" ? RV_GREY : RV_INK)),v.frLimit,true);
   if(v.edgeAction!="")
     {
      int ny=top+(SW_EDGE_ROWS+1)*rowH+5;
      m_c.Line(x1+14,ny-3,x2-14,ny-3,A(RV_LINE));
      Wrapped(x1+14,ny+1,v.edgeAction,RV_INK,8,false,x2-x1-28,12,2);
     }
   PanelBench(x1,x2,y2,v.lim.edgeName,"edge");
  }

//+------------------------------------------------------------------+
//| Balance curve; max drawdown = outlined, hatched band + bracket,  |
//| label in the plot's top-left corner (never on the line)          |
//+------------------------------------------------------------------+
void CSWReportView::DrawEquity(CSWVerdict *v,const int x1,const int y1,const int x2,const int y2)
  {
   Text(x1,y1,"BALANCE (CLOSED TRADES)",RV_NAVY,11,true);
   int px1=x1+64,px2=x2-6,py1=y1+44,py2=y2-22;
   int nt=ArraySize(v.tClose);
   datetime t0=v.worldFrom,t1=v.worldTo;
   if(t0==0 || t1<=t0)
     {
      if(nt>0)
        {
         t0=v.tClose[0];
         t1=v.tClose[nt-1];
        }
      if(t1<=t0)
         t1=t0+86400;
     }
   double span=(double)(t1-t0);
   double bal=v.deposit,lo=v.deposit,hi=v.deposit;
   for(int i=0;i<nt;i++)
     {
      bal+=v.tPnl[i];
      lo=MathMin(lo,bal);
      hi=MathMax(hi,bal);
     }
   if(hi-lo<1e-9)
     {
      hi+=1;
      lo-=1;
     }
   double pad=(hi-lo)*0.08;
   double yHi=hi+pad,yLo=lo-pad;
//--- drawdown label above the plot, top-left
   if(v.ddMoney>0)
      FitText(px1,y1+22,StringFormat("Closed drawdown %s (%s | max %.0f%%), %s to %s",Money(-v.ddMoney),SW_BalPct(v.rk[1][0]),v.lim.dd,
              TimeToString(v.ddPeakT,TIME_DATE),TimeToString(v.ddTroughT,TIME_DATE)),
              (v.rkPass[1][0] ? RV_INK : RV_FAIL),9,true,px2-px1);
//--- regime shading (same colours as the world chart markers); labels only on bands wide enough to read
   for(int i=0;i<ArraySize(v.bandLabel);i++)
     {
      int a=px1+(int)((double)(MathMax(v.bandT0[i],t0)-t0)/span*(px2-px1));
      int b=px1+(int)((double)(MathMin(v.bandT1[i],t1)-t0)/span*(px2-px1));
      if(b<px1 || a>px2)
         continue;
      color rc=SW_RegimeColor(v.bandLabel[i]);
      m_c.FillRectangle(a,py1,MathMax(a+1,b),py2,A(Mix(rc,clrWhite,0.84)));
      if(b-a>=90)
         FitText(a+4,py1+3,Short(v.bandLabel[i]),Mix(rc,RV_INK,0.35),8,true,b-a-8);
     }
   m_c.Rectangle(px1,py1,px2,py2,A(RV_LINE));
//--- drawdown band: outline + diagonal hatch, plus a bracket from peak to trough balance
   if(v.ddMoney>0 && v.ddTroughT>v.ddPeakT)
     {
      int a=px1+(int)((double)(MathMax(v.ddPeakT,t0)-t0)/span*(px2-px1));
      int b=px1+(int)((double)(MathMin(v.ddTroughT,t1)-t0)/span*(px2-px1));
      if(b-a<3)
         b=a+3;
      color hc=Mix(RV_FAIL,clrWhite,0.70);
      for(int s=a-(py2-py1);s<b;s+=8)
        {
         //--- 45-degree hatch line clipped to [a,b] x [py1,py2]
         int xs=s,ys=py2,xe=s+(py2-py1),ye=py1;
         if(xs<a)
           {
            ys-= (a-xs);
            xs=a;
           }
         if(xe>b)
           {
            ye+=(xe-b);
            xe=b;
           }
         if(xs<xe)
            m_c.Line(xs,ys,xe,ye,A(hc));
        }
      m_c.Rectangle(a,py1,b,py2,A(Mix(RV_FAIL,clrWhite,0.35)));
      int yp=py2-(int)((v.ddPeakBal-yLo)/(yHi-yLo)*(py2-py1));
      int yt=py2-(int)((v.ddTroughBal-yLo)/(yHi-yLo)*(py2-py1));
      int bx=MathMin(b+6,px2-4);
      m_c.Line(bx,yp,bx,yt,A(RV_FAIL));
      m_c.Line(bx+1,yp,bx+1,yt,A(RV_FAIL));
      m_c.Line(bx-4,yp,bx+5,yp,A(RV_FAIL));
      m_c.Line(bx-4,yt,bx+5,yt,A(RV_FAIL));
     }
//--- axes
   int yd=py2-(int)((v.deposit-yLo)/(yHi-yLo)*(py2-py1));
   for(int xx=px1;xx<px2;xx+=8)
      m_c.Line(xx,yd,MathMin(xx+4,px2),yd,A(RV_GREY));
//--- the deposit label keeps its place on the dashed line; the high/low labels move away from it when they would
//    overlap (there is free space above and below the plot) and are left out when they show the same number
   string sDep=DoubleToString(v.deposit,0),sHi=DoubleToString(hi,0),sLo=DoubleToString(lo,0);
   const int lab=17;                                        // label height at 9 pt, with a small gap
   Text(px1-6,yd,sDep,RV_MUTED,9,true,TA_RIGHT|TA_VCENTER);
   if(sHi!=sDep)
      Text(px1-6,MathMin(py1,yd-lab/2-lab),sHi,RV_MUTED,9,false,TA_RIGHT|TA_TOP);
   if(sLo!=sDep)
      Text(px1-6,MathMax(py2,yd+lab/2+lab),sLo,RV_MUTED,9,false,TA_RIGHT|TA_BOTTOM);
   Text(px1,py2+4,TimeToString(t0,TIME_DATE),RV_MUTED,9,false);
   Text(px2,py2+4,TimeToString(t1,TIME_DATE),RV_MUTED,9,false,TA_RIGHT|TA_TOP);
//--- step curve, 2 px
   int lx=px1,ly=yd;
   bal=v.deposit;
   for(int i=0;i<nt;i++)
     {
      bal+=v.tPnl[i];
      datetime tc=(datetime)MathMax(MathMin(v.tClose[i],t1),t0);
      int cx=px1+(int)((double)(tc-t0)/span*(px2-px1));
      int cy=py2-(int)((bal-yLo)/(yHi-yLo)*(py2-py1));
      m_c.Line(lx,ly,cx,ly,A(RV_NAVY));
      m_c.Line(lx,ly+1,cx,ly+1,A(RV_NAVY));
      m_c.Line(cx,ly,cx,cy,A(RV_NAVY));
      m_c.Line(cx+1,ly,cx+1,cy,A(RV_NAVY));
      lx=cx;
      ly=cy;
     }
   m_c.Line(lx,ly,px2,ly,A(RV_NAVY));
   m_c.Line(lx,ly+1,px2,ly+1,A(RV_NAVY));
   if(nt==0)
      Text((px1+px2)/2,(py1+py2)/2,"No trades",RV_MUTED,12,true,TA_CENTER|TA_VCENTER);
  }

//+------------------------------------------------------------------+
//| Profit by regime type. Bars + values stay inside the panel; each |
//| value sits right at the end of its bar.                          |
//+------------------------------------------------------------------+
void CSWReportView::DrawRegimes(CSWVerdict *v,const int x1,const int y1,const int x2,const int y2)
  {
   Text(x1,y1,"PROFIT BY REGIME",RV_NAVY,11,true);
   int n=ArraySize(v.regimes);
   if(n==0)
     {
      FitText(x1,y1+34,"Regime changes were not injected.",RV_MUTED,10,false,x2-x1);
      return;
     }
   double maxPos=0,maxNeg=0;
   for(int i=0;i<n;i++)
     {
      maxPos=MathMax(maxPos,v.regimes[i].net);
      maxNeg=MathMax(maxNeg,-v.regimes[i].net);
     }
   Font(10,true);
   int valW=m_c.TextWidth("-0000.00")+6;    // room for the widest label actually drawn (e.g. +1,303,575.21)
   for(int i=0;i<n;i++)
      valW=MathMax(valW,m_c.TextWidth(Money(v.regimes[i].net))+6);
   int area1=x1+(maxNeg>0 ? valW : 0),area2=x2-(maxPos>0 ? valW : 0);
   if(area2-area1<40)
      area2=area1+40;
   double tot=maxPos+maxNeg;
   if(tot<=0)
      tot=1;
   int zero=area1+(int)MathRound((area2-area1)*maxNeg/tot);
   double scale=(area2-area1)/tot;
   int top=y1+28;
   int rowH=MathMin(48,(y2-top)/n);
   for(int i=0;i<n;i++)
     {
      int ry=top+i*rowH;
      bool thin=(v.regimes[i].trades>0 && v.regimes[i].trades<SW_MIN_REGIME_TRADES);
      m_c.FillRectangle(x1,ry+3,x1+4,ry+15,A(RegimeTint(v.regimes[i].label)));
      FitText(x1+10,ry,Short(v.regimes[i].label)+StringFormat("  %d trades%s",v.regimes[i].trades,(thin ? ", too few" : "")),
              (thin ? RV_MUTED : RV_INK),9,true,x2-x1-10);
      int by=ry+19,bh=MathMax(8,MathMin(16,rowH-26));
      int len=(int)MathRound(MathAbs(v.regimes[i].net)*scale);
      color bc=(v.regimes[i].trades==0 || thin ? RV_GREY : (v.regimes[i].net<0 ? RV_FAIL : RV_PASS));
      string val=Money(v.regimes[i].net);
      if(v.regimes[i].net>=0)
        {
         int b2=MathMin(zero+MathMax(len,2),area2);
         m_c.FillRectangle(zero,by,b2,by+bh,A(bc));
         Text(b2+4,by+bh/2,val,(bc==RV_GREY ? RV_MUTED : RV_INK),10,true,TA_LEFT|TA_VCENTER);
        }
      else
        {
         int b1=MathMax(zero-MathMax(len,2),area1);
         m_c.FillRectangle(b1,by,zero,by+bh,A(bc));
         Text(b1-4,by+bh/2,val,(bc==RV_GREY ? RV_MUTED : RV_FAIL),10,true,TA_RIGHT|TA_VCENTER);
        }
     }
   m_c.Line(zero,top+17,zero,top+n*rowH-4,A(RV_GREY));
  }

//+------------------------------------------------------------------+
//| Shocks: one line in absolute amounts, over a thin strip          |
//+------------------------------------------------------------------+
void CSWReportView::DrawShocks(CSWVerdict *v,const int y1,const int y2)
  {
   string s=v.shockLine;
   string rest=(StringFind(s,"Shocks: ")==0 ? StringSubstr(s,8) : s);
   Font(11,true);
   m_c.TextOut(RV_M,y1,"Shocks:",A(RV_NAVY),TA_LEFT|TA_TOP);
   int w=m_c.TextWidth("Shocks:")+8;
   FitText(RV_M+w,y1,rest,(v.swanNet<0 ? RV_FAIL : RV_INK),11,false,RV_W-2*RV_M-w);
   int ns=ArraySize(v.swans);
   if(ns==0)
      return;
   int top=y1+23,bot=MathMin(y2,top+7);
   double cw=(double)(RV_W-2*RV_M)/ns;
   for(int i=0;i<ns;i++)
     {
      int a=RV_M+(int)(i*cw),b=RV_M+(int)((i+1)*cw)-(cw>4 ? 1 : 0);
      color c=(v.swans[i].exposed==0 ? RV_LINE : (v.swans[i].net<0 ? RV_FAIL : RV_PASS));
      m_c.FillRectangle(a,top,MathMax(a,b),bot,A(c));
     }
  }

//+------------------------------------------------------------------+
//| WHY: diagnosis only; heading follows the verdict                 |
//+------------------------------------------------------------------+
void CSWReportView::DrawWhy(CSWVerdict *v,const int x1,const int y1,const int x2,const int y2)
  {
   Text(x1,y1,SW_WhyHeading(v.decision),RV_NAVY,11,true);
   int y=y1+24;
   int n=ArraySize(v.reasons);
   if(n==0)
     {
      Text(x1,y,"All risk and edge benchmarks passed.",RV_INK,11,false);
      return;
     }
   for(int i=0;i<n && y<y2-16;i++)
     {
      Font(10,true);
      m_c.TextOut(x1,y,IntegerToString(i+1)+".",A(RV_INK),TA_LEFT|TA_TOP);
      int lines=MathMax(1,MathMin(2,(y2-y)/17));
      y=Wrapped(x1+18,y,v.reasons[i],RV_INK,10,(i==0),x2-x1-18,17,lines)+3;
     }
  }

//+------------------------------------------------------------------+
//| NOTICE: coverage statement (no recommendations)                  |
//+------------------------------------------------------------------+
void CSWReportView::DrawNotice(CSWVerdict *v,const SWBuildResult &st,const int x1,const int y1,const int x2,const int y2)
  {
   Box(x1,y1,x2,y2,RV_TILE,RV_LINE);
   m_c.FillRectangle(x1,y1,x1+4,y2,A(RV_NAVY));
   Text(x1+18,y1+10,"NOTICE",RV_NAVY,11,true);
   string text=v.notice;
   if(st.ok && st.seed!=0)
      text+=StringFormat(" This run used seed %I64u.",st.seed);
   Wrapped(x1+18,y1+34,text,RV_INK,10,false,x2-x1-32,17,MathMax(1,(y2-y1-40)/17));
  }

//+------------------------------------------------------------------+
//| Copy the master page to the chart, box-scaled to fit the window  |
//+------------------------------------------------------------------+
bool CSWReportView::Present(void)
  {
   int cw=(int)ChartGetInteger(m_chart,CHART_WIDTH_IN_PIXELS);
   int ch=(int)ChartGetInteger(m_chart,CHART_HEIGHT_IN_PIXELS);
   double s=1.0;
   if(cw>50 && ch>50)
      s=MathMin(1.0,MathMin((double)cw/RV_W,(double)ch/RV_H));
   int vw=MathMax(1,(int)MathFloor(RV_W*s)),vh=MathMax(1,(int)MathFloor(RV_H*s));
   if(m_vw==0)
     {
      if(!m_v.CreateBitmapLabel(m_chart,0,RV_OBJ,0,0,vw,vh,COLOR_FORMAT_XRGB_NOALPHA))
         return(false);
     }
   else
      if(vw!=m_vw || vh!=m_vh)
         m_v.Resize(vw,vh);
   m_vw=vw;
   m_vh=vh;
   if(s>=0.999)
     {
      for(int y=0;y<RV_H;y++)
         for(int x=0;x<RV_W;x++)
            m_v.PixelSet(x,y,m_c.PixelGet(x,y));
     }
   else
     {
      //--- box filter: average every master pixel that falls into the destination pixel
      for(int dy=0;dy<vh;dy++)
        {
         int sy0=(int)(dy/s),sy1=MathMin(RV_H,MathMax(sy0+1,(int)((dy+1)/s)));
         for(int dx=0;dx<vw;dx++)
           {
            int sx0=(int)(dx/s),sx1=MathMin(RV_W,MathMax(sx0+1,(int)((dx+1)/s)));
            uint r=0,g=0,b=0,cnt=0;
            for(int sy=sy0;sy<sy1;sy++)
               for(int sx=sx0;sx<sx1;sx++)
                 {
                  uint p=m_c.PixelGet(sx,sy);
                  r+=(p>>16)&0xFF;
                  g+=(p>>8)&0xFF;
                  b+=p&0xFF;
                  cnt++;
                 }
            if(cnt==0)
               cnt=1;
            m_v.PixelSet(dx,dy,0xFF000000|((r/cnt)<<16)|((g/cnt)<<8)|(b/cnt));
           }
        }
     }
   m_v.Update(true);
   return(true);
  }

//--- called periodically: rescale after the report window was resized
void CSWReportView::Refit(void)
  {
   if(!m_ready || m_chart==0 || ChartSymbol(m_chart)=="")
      return;
   int cw=(int)ChartGetInteger(m_chart,CHART_WIDTH_IN_PIXELS);
   int ch=(int)ChartGetInteger(m_chart,CHART_HEIGHT_IN_PIXELS);
   double s=MathMin(1.0,MathMin((double)cw/RV_W,(double)ch/RV_H));
   int vw=(int)MathFloor(RV_W*s),vh=(int)MathFloor(RV_H*s);
   if(cw>50 && ch>50 && (vw!=m_vw || vh!=m_vh))
      Present();
  }

//+------------------------------------------------------------------+
//| Draw the master page, then show it on its own chart              |
//+------------------------------------------------------------------+
bool CSWReportView::Render(CSWVerdict *v,const SWBuildResult &st,const string chartSymbol,const ENUM_TIMEFRAMES tf,string &err)
  {
   err="";
   if(CheckPointer(v)==POINTER_INVALID || !v.valid)
     {
      err="Press ANALYZE first.";
      return(false);
     }
   if(m_chart==0 || ChartSymbol(m_chart)=="")
     {
      m_v.Destroy();
      m_vw=0;
      m_vh=0;
      m_chart=ChartOpen(chartSymbol,tf);
      if(m_chart==0)
        {
         err=StringFormat("Could not open a chart for the report (error %d).",GetLastError());
         return(false);
        }
     }
   ChartSetInteger(m_chart,CHART_SHOW,false);
   ChartSetInteger(m_chart,CHART_AUTOSCROLL,false);
   if(!m_ready)
     {
      if(!m_c.Create(RV_MASTER,RV_W,RV_H,COLOR_FORMAT_XRGB_NOALPHA))
        {
         err=StringFormat("Could not create the report canvas (error %d).",GetLastError());
         return(false);
        }
      m_ready=true;
     }
   m_c.Erase(A(clrWhite));
   DrawHeader(v,st);
   DrawBanner(v);
   DrawRisk(v,RV_M,140,634,416);
   DrawEdge(v,646,140,RV_W-RV_M,416);
   DrawEquity(v,RV_M,428,860,640);
   DrawRegimes(v,884,428,RV_W-RV_M,640);
   m_c.Line(RV_M,648,RV_W-RV_M,648,A(RV_LINE));
   DrawShocks(v,656,686);
   m_c.Line(RV_M,694,RV_W-RV_M,694,A(RV_LINE));
   DrawWhy(v,RV_M,702,760,824);
   DrawNotice(v,st,780,702,RV_W-RV_M,824);
   FitText(RV_M,832,"Synthetic world: a stress test, not a forecast. Positions rebuilt from Strategy Tester deals. "
           "Floating drawdown is MT5's own figure. Edge at extra cost is an estimate.",
           RV_MUTED,9,false,RV_W-2*RV_M);
   m_c.Update(false);
   if(!Present())
     {
      err=StringFormat("Could not show the report (error %d).",GetLastError());
      return(false);
     }
   ChartSetInteger(m_chart,CHART_BRING_TO_TOP,true);
   ChartRedraw(m_chart);
   return(true);
  }

//--- export the full-size master page as an image in MQL5\Files
bool CSWReportView::Save(string &path)
  {
   path="";
   if(!m_ready)
      return(false);
   if(!ResourceSave(m_c.ResourceName(),RV_IMAGE_FILE))
      return(false);
   path=TerminalInfoString(TERMINAL_DATA_PATH)+"\\MQL5\\Files\\"+RV_IMAGE_FILE;
   return(true);
  }

#endif // SINGLEWORLD_PRESENT_MQH
//+------------------------------------------------------------------+
