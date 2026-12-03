//+------------------------------------------------------------------+
//|                                        SingleWorldLabDialog.mqh  |
//|  Dashboard for the SingleWorld Lab EA: 1 Build | 2 Test | 3 Analyze |
//+------------------------------------------------------------------+
#ifndef SINGLEWORLD_LABDIALOG_MQH
#define SINGLEWORLD_LABDIALOG_MQH

#include <Controls\Dialog.mqh>
#include <Controls\Button.mqh>
#include <Controls\Edit.mqh>
#include <Controls\Label.mqh>
#include <Controls\ComboBox.mqh>
#include <Controls\Panel.mqh>

#include "SingleWorldBuild.mqh"
#include "SingleWorldXlsx.mqh"
#include "SingleWorldPresent.mqh"

//--- MT5's own default name for a tester report: ReportTester-<account login>.xlsx
string SW_ReportFileName(void)
  {
   return("ReportTester-"+IntegerToString(AccountInfoInteger(ACCOUNT_LOGIN))+".xlsx");
  }
#define LAB_REPORT_FILE   SW_ReportFileName()
#define LAB_WRAP          56      // chars per line: fits the panel at 150% Windows scaling (labels max 63)
#define LAB_FIELDS        8
#define LAB_BUILD_LINES   13
#define LAB_TEST_LINES    24
#define LAB_AN_LINES      21
#define LAB_LH            14      // text line height (px)
#define LAB_W             640
#define LAB_H             510     // CAppDialog force-minimises a dialog taller than the chart

//--- colours (dialog client area is light)
#define LAB_INK      clrBlack
#define LAB_MUTED    C'90,90,90'
#define LAB_GOOD     C'0,128,0'
#define LAB_BAD      C'190,30,30'
#define LAB_WARN     C'200,110,0'
#define LAB_HEAD     C'20,60,140'

//+------------------------------------------------------------------+
//| Word-wrap to lines of at most `width` characters                 |
//+------------------------------------------------------------------+
int SW_Wrap(const string text,const int width,string &out[])
  {
   ArrayResize(out,0);
   string words[];
   int nw=StringSplit(text,' ',words);
   string line="";
   for(int i=0;i<nw;i++)
     {
      string w=words[i];
      if(w=="")
         continue;
      while(StringLen(w)>width)          // very long tokens (paths): hard split
        {
         if(line!="")
           {
            int n=ArraySize(out);
            ArrayResize(out,n+1);
            out[n]=line;
            line="";
           }
         int n2=ArraySize(out);
         ArrayResize(out,n2+1);
         out[n2]=StringSubstr(w,0,width);
         w=StringSubstr(w,width);
        }
      if(line=="")
         line=w;
      else
         if(StringLen(line)+1+StringLen(w)<=width)
            line+=" "+w;
         else
           {
            int n=ArraySize(out);
            ArrayResize(out,n+1);
            out[n]=line;
            line=w;
           }
     }
   if(line!="")
     {
      int n=ArraySize(out);
      ArrayResize(out,n+1);
      out[n]=line;
     }
   return(ArraySize(out));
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
class CLabDialog : public CAppDialog
  {
private:
   int               m_page;
   bool              m_ready;          // pages exist (CAppDialog::Create calls Maximize before they do)
   SWBuildParams     m_def;
   double            m_mult;
   int               m_targetHits;
   CSWVerdict        m_verdict;
   CSWReportView     m_view;
   //--- one container per tab. The Controls library offers mouse clicks to every child whether or not it is
   //    visible (CWnd::OnMouseEvent never checks visibility), so hidden controls of other tabs swallowed the
   //    BUILD WORLD click. Containers do check IS_VISIBLE, so a hidden page never sees clicks.
   CWndContainer     m_pg[3];
   //--- tabs
   CButton           m_tab[3];
   //--- page 1: build
   CLabel            m_fLbl[LAB_FIELDS];
   CLabel            m_srcVal;
   CEdit             m_eSymbol,m_eSeed,m_eLookback,m_eSwans,m_eWarmup,m_eSegments;
   CComboBox         m_cMode;
   CButton           m_btnBuild,m_btnChart,m_btnLastSeed,m_btnDelWorld;
   bool              m_delWorldArmed;   // same two-click confirmation as DELETE RUN
   datetime          m_delWorldAt;
   CLabel            m_bOut[LAB_BUILD_LINES];
   //--- page 2: test
   CLabel            m_tOut[LAB_TEST_LINES];
   //--- page 3: analyze
   CButton           m_btnAnalyze,m_btnReport,m_btnUseRec,m_btnDelete;
   bool              m_delArmed;        // first DELETE RUN click arms, second (within 10 s) deletes
   datetime          m_delArmedAt;
   CPanel            m_banner;
   CLabel            m_bannerTxt;
   CLabel            m_seedLbl;
   CLabel            m_riskLbl,m_edgeLbl;
   CComboBox         m_cRisk,m_cEdge;    // benchmark profiles, applied at analysis time
   SWLimits          m_custom;           // numbers for the Custom profiles (EA inputs)
   double            m_extraPoints;      // fixed extra cost per trade in points (0 = one typical spread)
   ENUM_SW_RISK_PROFILE m_riskDef;
   ENUM_SW_EDGE_PROFILE m_edgeDef;
   CEdit             m_seedVal;         // read-only but selectable, so Ctrl+C works
   CLabel            m_aOut[LAB_AN_LINES];

   bool              MakeLabel(CWndContainer &pg,CLabel &l,const string id,const int x1,const int y1,const int x2,const int y2,
                               const int size,const string font,const color clr);
   bool              MakeEdit(CWndContainer &pg,CEdit &e,const string id,const int x1,const int y1,const int x2,const int y2,
                              const string text);
   bool              MakeButton(CButton &b,const string id,const int x1,const int y1,const int x2,const int y2,const string text);
   //--- hover text: the Controls library has no tooltip API, but every control is a chart object named m_name+id
   void              Tip(const string id,const string text) { ObjectSetString(m_chart_id,m_name+id,OBJPROP_TOOLTIP,text); }
   void              AddTooltips(void);
   void              ClearLines(CLabel &arr[],const int n);
   int               PutLine(CLabel &arr[],const int n,int row,const string text,const color clr);
   int               PutWrapped(CLabel &arr[],const int n,int row,const string text,const color clr);
   void              FillBuildPage(void);
   void              ShowBuildResult(const SWBuildResult &r);
   void              ShowVerdict(void);
   void              RefreshSeed(void);
   color             HeadColor(const string head);

public:
                     CLabDialog(void) : m_page(0),m_ready(false),m_mult(2.5),m_targetHits(10),m_extraPoints(0),m_delWorldArmed(false),
                                        m_delWorldAt(0),m_delArmed(false),m_delArmedAt(0) {}
   void              Setup(const SWBuildParams &def,const double outsizedMult,const int targetHits,
                           const ENUM_SW_RISK_PROFILE riskProfile,const ENUM_SW_EDGE_PROFILE edgeProfile,
                           const SWLimits &custom,const double extraPoints)
     {
      m_def=def;
      m_mult=outsizedMult;
      m_targetHits=MathMax(1,targetHits);
      m_riskDef=riskProfile;
      m_edgeDef=edgeProfile;
      m_custom=custom;
      m_extraPoints=MathMax(0.0,extraPoints);
     }
   virtual bool      Create(const long chart,const string name,const int subwin,const int x1,const int y1,const int x2,const int y2);
   virtual bool      OnEvent(const int id,const long &lparam,const double &dparam,const string &sparam);
   void              ShowPage(const int p);
   void              RefreshTest(void);
   void              OnTimerTick(void) { m_view.Refit(); }   // rescale the report after its window is resized
   void              CloseReport(void) { m_view.Close(); }   // called from OnDeinit

protected:
   //--- every restore path (min/max button, forced re-maximise, saved state) ends in Maximize(), which shows the
   //    whole client area, i.e. all three tabs at once. Re-apply the current tab afterwards.
   virtual void      Maximize(void)
     {
      CAppDialog::Maximize();
      HideMinMaxButton();          // the dashboard is always shown: no minimize button
      if(m_ready)
         ShowPage(m_page);
     }
   //--- never minimize. CAppDialog force-minimizes on every chart change while the chart looks shorter than the
   //    dialog (e.g. after clicking another chart) and never restores it; the user wants it always visible.
   virtual void      Minimize(void)
     {
      Maximize();
     }
   //--- m_button_minmax is private in CAppDialog, so reach its chart object by name (CAppDialog names it +"MinMax")
   void              HideMinMaxButton(void)
     {
      string obj=m_name+"MinMax";
      ObjectSetInteger(m_chart_id,obj,OBJPROP_STATE,false);
      ObjectSetInteger(m_chart_id,obj,OBJPROP_TIMEFRAMES,OBJ_NO_PERIODS);
     }
   virtual void      OnClickButtonMinMax(void) { Maximize(); }
   void              OnClickTab0(void) { ShowPage(0); }
   void              OnClickTab1(void) { RefreshTest(); ShowPage(1); }
   void              OnClickTab2(void) { ShowPage(2); }
   void              OnClickBuild(void);
   void              OnClickChart(void);
   void              OnClickAnalyze(void);
   void              OnClickReport(void);
   void              OnClickUseRec(void);
   void              OnClickLastSeed(void);
   void              OnChangeProfile(void);
   void              CurrentLimits(SWLimits &l);
   void              OnClickDelete(void);
   void              OnClickDeleteWorld(void);
   int               DeleteFiles(const string &names[],const bool &common[],const int n,int &missing,string &failedList);
  };

//+------------------------------------------------------------------+
EVENT_MAP_BEGIN(CLabDialog)
ON_EVENT(ON_CLICK,m_btnDelWorld,OnClickDeleteWorld)
ON_EVENT(ON_CLICK,m_btnDelete,OnClickDelete)
ON_EVENT(ON_CLICK,m_btnLastSeed,OnClickLastSeed)
ON_EVENT(ON_CHANGE,m_cRisk,OnChangeProfile)
ON_EVENT(ON_CHANGE,m_cEdge,OnChangeProfile)
ON_EVENT(ON_CLICK,m_btnReport,OnClickReport)
ON_EVENT(ON_CLICK,m_btnUseRec,OnClickUseRec)
ON_EVENT(ON_CLICK,m_tab[0],OnClickTab0)
ON_EVENT(ON_CLICK,m_tab[1],OnClickTab1)
ON_EVENT(ON_CLICK,m_tab[2],OnClickTab2)
ON_EVENT(ON_CLICK,m_btnBuild,OnClickBuild)
ON_EVENT(ON_CLICK,m_btnChart,OnClickChart)
ON_EVENT(ON_CLICK,m_btnAnalyze,OnClickAnalyze)
EVENT_MAP_END(CAppDialog)

//+------------------------------------------------------------------+
bool CLabDialog::MakeLabel(CWndContainer &pg,CLabel &l,const string id,const int x1,const int y1,const int x2,const int y2,
                           const int size,const string font,const color clr)
  {
   if(!l.Create(m_chart_id,m_name+id,m_subwin,x1,y1,x2,y2))
      return(false);
   l.Text(" ");
   l.Font(font);
   l.FontSize(size);
   l.Color(clr);
   return(pg.Add(l));
  }

bool CLabDialog::MakeEdit(CWndContainer &pg,CEdit &e,const string id,const int x1,const int y1,const int x2,const int y2,
                          const string text)
  {
   if(!e.Create(m_chart_id,m_name+id,m_subwin,x1,y1,x2,y2))
      return(false);
   e.Text(text);
   return(pg.Add(e));
  }

//--- creates the button only; the caller adds it to a page or to the dialog
bool CLabDialog::MakeButton(CButton &b,const string id,const int x1,const int y1,const int x2,const int y2,const string text)
  {
   if(!b.Create(m_chart_id,m_name+id,m_subwin,x1,y1,x2,y2))
      return(false);
   b.Text(text);
   return(true);
  }

//+------------------------------------------------------------------+
bool CLabDialog::Create(const long chart,const string name,const int subwin,const int x1,const int y1,const int x2,const int y2)
  {
   if(!CAppDialog::Create(chart,name,subwin,x1,y1,x2,y2))
      return(false);
   int cw=ClientAreaWidth(),ch=ClientAreaHeight();
   int W=cw-10;
//--- page containers first, covering the client area (children use client-area coordinates)
   for(int i=0;i<3;i++)
     {
      if(!m_pg[i].Create(m_chart_id,m_name+"Pg"+IntegerToString(i),m_subwin,0,0,cw,ch))
         return(false);
      if(!Add(m_pg[i]))
         return(false);
     }

//--- page 1: form
   string lbl[LAB_FIELDS]={"Source (this chart)","Custom symbol name","Random seed (0 = random)","Lookback bars",
                           "Black swans (% of time)","Regime length (% of world)","Warm-up days","Perturbation mode"};
   int y0=38,rh=24,eh=20,xl=10,xe=220,xr=430,lh=LAB_LH;
   for(int i=0;i<LAB_FIELDS;i++)
     {
      if(!MakeLabel(m_pg[0],m_fLbl[i],"FL"+IntegerToString(i),xl,y0+i*rh+3,xe-6,y0+i*rh+19,9,"Arial",LAB_INK))
         return(false);
      m_fLbl[i].Text(lbl[i]);
     }
   if(!MakeLabel(m_pg[0],m_srcVal,"Src",xe,y0+3,W,y0+19,9,"Arial Bold",LAB_HEAD))
      return(false);
   if(!MakeEdit(m_pg[0],m_eSymbol,"ESym",xe,y0+1*rh,xr,y0+1*rh+eh,m_def.customSymbol))
      return(false);
   if(!MakeEdit(m_pg[0],m_eSeed,"ESeed",xe,y0+2*rh,xr,y0+2*rh+eh,(m_def.seed==0 ? "0" : StringFormat("%I64u",m_def.seed))))
      return(false);
   if(!MakeButton(m_btnLastSeed,"BLastSeed",xr+6,y0+2*rh,W,y0+2*rh+eh,"LOAD LAST SEED") || !m_pg[0].Add(m_btnLastSeed))
      return(false);
   if(!MakeEdit(m_pg[0],m_eLookback,"ELook",xe,y0+3*rh,xr,y0+3*rh+eh,IntegerToString(m_def.lookbackBars)))
      return(false);
   if(!MakeEdit(m_pg[0],m_eSwans,"ESwan",xe,y0+4*rh,xr,y0+4*rh+eh,DoubleToString(m_def.swanPct,1)))
      return(false);
   if(!MakeEdit(m_pg[0],m_eSegments,"ESeg",xe,y0+5*rh,xr,y0+5*rh+eh,DoubleToString(m_def.regimeLenPct,1)))
      return(false);
   if(!MakeEdit(m_pg[0],m_eWarmup,"EWarm",xe,y0+6*rh,xr,y0+6*rh+eh,IntegerToString(m_def.warmupDays)))
      return(false);
   int yb=y0+LAB_FIELDS*rh+4;
   if(!MakeButton(m_btnBuild,"BBuild",xl,yb,xe-10,yb+28,"BUILD WORLD") || !m_pg[0].Add(m_btnBuild))
      return(false);
   if(!MakeButton(m_btnChart,"BChart",xe,yb,xr,yb+28,"Open world chart") || !m_pg[0].Add(m_btnChart))
      return(false);
   if(!MakeButton(m_btnDelWorld,"BDelWorld",xr+6,yb,W,yb+28,"DELETE WORLD") || !m_pg[0].Add(m_btnDelWorld))
      return(false);
   int yo=yb+36;
   for(int i=0;i<LAB_BUILD_LINES;i++)
      if(!MakeLabel(m_pg[0],m_bOut[i],"BO"+IntegerToString(i),xl,yo+i*lh,W,yo+i*lh+lh-1,9,"Consolas",LAB_INK))
         return(false);
//--- combo last on its page: its drop-down list opens over the controls below it and must win the clicks there
   if(!m_cMode.Create(m_chart_id,m_name+"CMode",m_subwin,xe,y0+7*rh,xr,y0+7*rh+eh))
      return(false);
   m_cMode.ItemAdd("Block bootstrap",MODE_BLOCK_BOOTSTRAP);
   m_cMode.ItemAdd("Bar shuffle",MODE_BAR_SHUFFLE);
   m_cMode.ItemAdd("Volatility + drift",MODE_VOL_DRIFT);
   if(!m_pg[0].Add(m_cMode))
      return(false);
   m_cMode.SelectByValue((long)m_def.mode);

//--- page 2: instructions
   for(int i=0;i<LAB_TEST_LINES;i++)
      if(!MakeLabel(m_pg[1],m_tOut[i],"TO"+IntegerToString(i),xl,40+i*lh,W,40+i*lh+lh-1,9,"Consolas",LAB_INK))
         return(false);

//--- page 3: analyze
   int bw=(W-xl-24)/4;
   if(!MakeButton(m_btnAnalyze,"BAnalyze",xl,38,xl+bw,64,"ANALYZE") || !m_pg[2].Add(m_btnAnalyze))
      return(false);
   if(!MakeButton(m_btnReport,"BReport",xl+bw+8,38,xl+2*bw+8,64,"OPEN REPORT") || !m_pg[2].Add(m_btnReport))
      return(false);
   if(!MakeButton(m_btnUseRec,"BUseRec",xl+2*bw+16,38,xl+3*bw+16,64,"USE IN BUILD") || !m_pg[2].Add(m_btnUseRec))
      return(false);
   if(!MakeButton(m_btnDelete,"BDelete",xl+3*bw+24,38,W,64,"DELETE RUN") || !m_pg[2].Add(m_btnDelete))
      return(false);
   if(!m_banner.Create(m_chart_id,m_name+"Banner",m_subwin,xl,70,W,98))
      return(false);
   m_banner.ColorBackground(C'235,235,235');
   m_banner.ColorBorder(C'200,200,200');
   if(!m_pg[2].Add(m_banner))
      return(false);
   if(!MakeLabel(m_pg[2],m_bannerTxt,"BannerT",xl+10,74,W-10,95,12,"Arial Black",clrWhite))
      return(false);
//--- profile row labels (the combos themselves are created after the text lines, see below)
   if(!MakeLabel(m_pg[2],m_riskLbl,"RiskL",xl,107,xl+40,123,9,"Arial Bold",LAB_HEAD))
      return(false);
   m_riskLbl.Text("Risk");
   if(!MakeLabel(m_pg[2],m_edgeLbl,"EdgeL",xl+306,107,xl+346,123,9,"Arial Bold",LAB_HEAD))
      return(false);
   m_edgeLbl.Text("Edge");
//--- seed row: shown so the user can retype it (or select + Ctrl+C) to rebuild the same world
   if(!MakeLabel(m_pg[2],m_seedLbl,"SeedL",xl,131,xl+120,147,9,"Arial Bold",LAB_HEAD))
      return(false);
   m_seedLbl.Text("World seed:");
   if(!MakeEdit(m_pg[2],m_seedVal,"SeedV",xl+122,128,W,148,"-"))
      return(false);
   m_seedVal.ReadOnly(true);
   for(int i=0;i<LAB_AN_LINES;i++)
      if(!MakeLabel(m_pg[2],m_aOut[i],"AO"+IntegerToString(i),xl,156+i*lh,W,156+i*lh+lh-1,9,"Consolas",LAB_INK))
         return(false);
//--- benchmark profiles: created LAST on the page so their drop-down lists win clicks over the text below
   if(!m_cRisk.Create(m_chart_id,m_name+"CRisk",m_subwin,xl+42,104,xl+296,124))
      return(false);
   m_cRisk.ItemAdd("Conservative (1% / 10% DD)",SW_RISK_CONSERVATIVE);
   m_cRisk.ItemAdd("Standard (2% / 20% DD)",SW_RISK_STANDARD);
   m_cRisk.ItemAdd("Aggressive (3% / 35% DD)",SW_RISK_AGGRESSIVE);
   m_cRisk.ItemAdd("Custom (EA inputs)",SW_RISK_CUSTOM);
   if(!m_pg[2].Add(m_cRisk))
      return(false);
   m_cRisk.SelectByValue((long)m_riskDef);
   if(!m_cEdge.Create(m_chart_id,m_name+"CEdge",m_subwin,xl+348,104,W,124))
      return(false);
   m_cEdge.ItemAdd("Strict (PF 1.40)",SW_EDGE_STRICT);
   m_cEdge.ItemAdd("Standard (PF 1.20)",SW_EDGE_STANDARD);
   m_cEdge.ItemAdd("Lenient (PF 1.05)",SW_EDGE_LENIENT);
   m_cEdge.ItemAdd("Custom (EA inputs)",SW_EDGE_CUSTOM);
   if(!m_pg[2].Add(m_cEdge))
      return(false);
   m_cEdge.SelectByValue((long)m_edgeDef);

//--- tabs LAST: the newest controls get the first look at every click
   string tabTxt[3]={"1  BUILD WORLD","2  RUN THE TEST","3  ANALYZE"};
   for(int i=0;i<3;i++)
      if(!MakeButton(m_tab[i],"Tab"+IntegerToString(i),8+i*(W/3),4,8+(i+1)*(W/3)-6,30,tabTxt[i]) || !Add(m_tab[i]))
         return(false);

   FillBuildPage();
   RefreshTest();
   PutLine(m_aOut,LAB_AN_LINES,0,"ANALYZE reads "+LAB_REPORT_FILE+" (see tab 2).",LAB_MUTED);
   PutLine(m_aOut,LAB_AN_LINES,1,"OPEN REPORT then shows the presentation page",LAB_MUTED);
   PutLine(m_aOut,LAB_AN_LINES,2,"and saves it as MQL5\\Files\\"+RV_IMAGE_FILE+".",LAB_MUTED);
   PutLine(m_aOut,LAB_AN_LINES,3,"USE IN BUILD copies the recommended stress",LAB_MUTED);
   PutLine(m_aOut,LAB_AN_LINES,4,"settings into tab 1.",LAB_MUTED);
   m_bannerTxt.Text(" ");
   RefreshSeed();
   AddTooltips();
   m_ready=true;
   ShowPage(m_page);
   return(true);
  }

//+------------------------------------------------------------------+
//| One plain sentence per setting / button, shown on mouse hover    |
//+------------------------------------------------------------------+
void CLabDialog::AddTooltips(void)
  {
   string tip[LAB_FIELDS];
   tip[0]="The real symbol and timeframe the world is built from: attach the Lab to the chart you want to stress.";
   tip[1]="Name of the synthetic symbol you pick in the Strategy Tester.";
   tip[2]="0 builds a new random world each time; reuse a seed to rebuild exactly the same world.";
   tip[3]="How many bars of real history are reshuffled into the world, i.e. how long the stress test runs.";
   tip[4]="Share of the test period hit by sudden extreme crashes or spikes; higher means more shocks.";
   tip[5]="How long each market regime (quiet, trending, high-volatility) lasts; smaller means more frequent switches.";
   tip[6]="Days of real price history placed before the world, so the EA's indicators are ready on day one.";
   tip[7]="How real history is reshuffled: block bootstrap keeps short-term patterns, bar shuffle scrambles bars, "
          "volatility + drift reshapes them.";
   string field[LAB_FIELDS]={"Src","ESym","ESeed","ELook","ESwan","ESeg","EWarm","CMode"};
   for(int i=0;i<LAB_FIELDS;i++)
     {
      Tip("FL"+IntegerToString(i),tip[i]);
      if(field[i]=="CMode")
        {
         Tip("CModeEdit",tip[i]);
         Tip("CModeDrop",tip[i]);
        }
      else
         Tip(field[i],tip[i]);
     }
   Tip("BBuild","Builds the synthetic world with these settings and loads it into the custom symbol.");
   Tip("BChart","Opens the world's chart with the regime and black swan markers.");
   Tip("BAnalyze","Reads "+LAB_REPORT_FILE+" from MQL5\\Files and shows the verdict.");
   Tip("BReport","Opens the one-page presentation report in its own window and saves it as an image.");
   Tip("BUseRec","Copies the suggested black-swan % and lookback into tab 1, so the next test puts the EA under more pressure.");
   Tip("CRiskEdit","Risk benchmarks: how much loss per trade and drawdown you accept. Changing it re-analyzes instantly.");
   Tip("CRiskDrop","Risk benchmarks: how much loss per trade and drawdown you accept. Changing it re-analyzes instantly.");
   Tip("CEdgeEdit","Edge benchmarks: how strong the edge must be (profit factor, trades). Changing it re-analyzes instantly.");
   Tip("CEdgeDrop","Edge benchmarks: how strong the edge must be (profit factor, trades). Changing it re-analyzes instantly.");
   Tip("SeedV","Seed of the last world built: enter it in tab 1 to rebuild exactly the same world.");
   Tip("BLastSeed","Fills the seed field with the seed of the last world built, to rebuild exactly that world.");
   Tip("BDelete","Deletes this test run's files (tester report, verdict, report image); the world itself is kept. "
       "Click twice to confirm.");
   Tip("BDelWorld","Removes the whole world: the custom symbol, its charts, its files and seed, plus any test run. "
       "Click twice to confirm.");
   Tip("Tab0","Step 1: build the synthetic stress world.");
   Tip("Tab1","Step 2: the exact Strategy Tester settings to use.");
   Tip("Tab2","Step 3: analyze the tester report and open the presentation report.");
  }

//+------------------------------------------------------------------+
void CLabDialog::ShowPage(const int p)
  {
   m_page=p;
//--- hide first, then show: a hidden container ignores mouse events entirely
   for(int i=0;i<3;i++)
      if(i!=p)
         m_pg[i].Hide();
   m_pg[p].Show();
   for(int i=0;i<3;i++)
     {
      m_tab[i].ColorBackground(i==p ? C'20,60,140' : C'225,225,225');
      m_tab[i].Color(i==p ? clrWhite : LAB_INK);
     }
   ChartRedraw(m_chart_id);
  }

//+------------------------------------------------------------------+
void CLabDialog::ClearLines(CLabel &arr[],const int n)
  {
   for(int i=0;i<n;i++)
     {
      arr[i].Text(" ");
      arr[i].Color(LAB_INK);
     }
  }

//--- one line; text longer than LAB_WRAP is word-wrapped onto the following rows, never cut off
int CLabDialog::PutLine(CLabel &arr[],const int n,int row,const string text,const color clr)
  {
   if(row<0 || row>=n)
      return(row);
   if(StringLen(text)<=LAB_WRAP)
     {
      arr[row].Text(text=="" ? " " : text);
      arr[row].Color(clr);
      return(row+1);
     }
   string parts[];
   int k=SW_Wrap(text,LAB_WRAP,parts);   // every part is <= LAB_WRAP chars
   for(int i=0;i<k && row<n;i++)
     {
      arr[row].Text(parts[i]);
      arr[row].Color(clr);
      row++;
     }
   return(row);
  }

int CLabDialog::PutWrapped(CLabel &arr[],const int n,int row,const string text,const color clr)
  {
   string parts[];
   int k=SW_Wrap(text,LAB_WRAP,parts);
   for(int i=0;i<k && row<n;i++)
      row=PutLine(arr,n,row,parts[i],clr);
   return(row);
  }

//+------------------------------------------------------------------+
void CLabDialog::FillBuildPage(void)
  {
   bool isCustom=(bool)SymbolInfoInteger(m_def.sourceSymbol,SYMBOL_CUSTOM);
   m_srcVal.Text(m_def.sourceSymbol+"  "+SW_TfName(m_def.timeframe)+(isCustom ? "  (CUSTOM - use a real symbol!)" : ""));
   m_srcVal.Color(isCustom ? LAB_BAD : LAB_HEAD);
   ClearLines(m_bOut,LAB_BUILD_LINES);
   int r=0;
   r=PutLine(m_bOut,LAB_BUILD_LINES,r,"Set the fields, then press BUILD WORLD.",LAB_MUTED);
   r=PutLine(m_bOut,LAB_BUILD_LINES,r,"Same seed = the identical world (fair EA comparisons).",LAB_MUTED);
   r=PutLine(m_bOut,LAB_BUILD_LINES,r,"Other settings: EA inputs (F7).",LAB_MUTED);
   SWBuildResult st;
   if(SW_LoadState(st))
     {
      r++;
      r=PutLine(m_bOut,LAB_BUILD_LINES,r,"Last world: "+st.symbol+"  seed "+StringFormat("%I64u",st.seed),LAB_INK);
      r=PutLine(m_bOut,LAB_BUILD_LINES,r,"            "+TimeToString(st.worldFrom,TIME_DATE)+" -> "+
                TimeToString(st.worldTo,TIME_DATE),LAB_INK);
     }
  }

//+------------------------------------------------------------------+
void CLabDialog::ShowBuildResult(const SWBuildResult &r)
  {
   ClearLines(m_bOut,LAB_BUILD_LINES);
   int row=0;
   if(!r.ok)
     {
      row=PutLine(m_bOut,LAB_BUILD_LINES,row,"BUILD FAILED",LAB_BAD);
      row=PutWrapped(m_bOut,LAB_BUILD_LINES,row,r.message,LAB_BAD);
      return;
     }
   if(r.isClone)
     {
      row=PutLine(m_bOut,LAB_BUILD_LINES,row,"DIAGNOSTIC CLONE BUILT (real data, no stress)",LAB_WARN);
      row=PutWrapped(m_bOut,LAB_BUILD_LINES,row,r.message,LAB_INK);
      row=PutLine(m_bOut,LAB_BUILD_LINES,row,"NEXT: tab 2. Afterwards set InpCloneRealData=false.",LAB_HEAD);
      return;
     }
   row=PutLine(m_bOut,LAB_BUILD_LINES,row,"WORLD BUILT  "+r.symbol+"  ("+SW_TfName(r.timeframe)+" from "+r.source+")",LAB_GOOD);
   row=PutLine(m_bOut,LAB_BUILD_LINES,row,StringFormat("World:    %s -> %s  (%d bars)",TimeToString(r.worldFrom,TIME_DATE),
               TimeToString(r.worldTo,TIME_DATE),r.worldBars),LAB_INK);
   row=PutLine(m_bOut,LAB_BUILD_LINES,row,StringFormat("Warm-up:  %d M1 bars from %s",r.warmBars,
               (r.warmFrom>0 ? TimeToString(r.warmFrom,TIME_DATE) : "-")),(r.warmBars>0 ? LAB_INK : LAB_WARN));
   row=PutLine(m_bOut,LAB_BUILD_LINES,row,StringFormat("Seed:     %I64u",r.seed),LAB_INK);
   row=PutLine(m_bOut,LAB_BUILD_LINES,row,StringFormat("Regimes:  %d (each ~%.1f%% of the world)",r.regimes,
               r.regimeLenActual),LAB_INK);
   row=PutLine(m_bOut,LAB_BUILD_LINES,row,StringFormat("Shocks:   %d black swans, %.1f%% of time (+%d secondary)",
               r.swans,r.swanPctActual,r.secondary),LAB_INK);
   row=PutLine(m_bOut,LAB_BUILD_LINES,row,StringFormat("Price:    %.2f - %.2f  (max drift %.0f%%)",r.priceLow,r.priceHigh,
               r.maxDriftPct),(r.maxDriftPct>SW_DRIFT_WARN_PCT ? LAB_BAD : LAB_INK));
   row=PutLine(m_bOut,LAB_BUILD_LINES,row,StringFormat("Specs and %d trade sessions copied from %s",r.sessions,r.source),LAB_INK);
   if(r.warning!="")
      row=PutWrapped(m_bOut,LAB_BUILD_LINES,row,"WARNING: "+r.warning,LAB_WARN);
   row++;
   PutLine(m_bOut,LAB_BUILD_LINES,row,"NEXT: open tab 2 (RUN THE TEST).",LAB_HEAD);
  }

//+------------------------------------------------------------------+
void CLabDialog::OnClickBuild(void)
  {
   m_delWorldArmed=false;
   SWBuildParams p=m_def;
   p.customSymbol=m_eSymbol.Text();
   StringTrimLeft(p.customSymbol);
   StringTrimRight(p.customSymbol);
   p.seed        =SW_ParseULong(m_eSeed.Text());
   p.lookbackBars=(int)StringToInteger(m_eLookback.Text());
   string sp=m_eSwans.Text(),rp=m_eSegments.Text();
   StringReplace(sp,"%","");
   StringReplace(rp,"%","");
   p.swanPct     =MathMax(0.0,StringToDouble(sp));
   p.regimeLenPct=MathMax(0.0,StringToDouble(rp));
   p.warmupDays  =(int)StringToInteger(m_eWarmup.Text());
   p.mode        =(ENUM_SW_PERTURBATION)m_cMode.Value();
   ClearLines(m_bOut,LAB_BUILD_LINES);
   PutLine(m_bOut,LAB_BUILD_LINES,0,"Building... (longer if history must download)",LAB_HEAD);
   ChartRedraw(m_chart_id);
   SWBuildResult r;
   SW_BuildWorld(p,r);
   ShowBuildResult(r);
   RefreshTest();
   RefreshSeed();
   ChartRedraw(m_chart_id);
  }

void CLabDialog::OnClickChart(void)
  {
   SWBuildResult st;
   string sym=m_eSymbol.Text();
   ENUM_TIMEFRAMES tf=m_def.timeframe;
   if(SW_LoadState(st))
     {
      sym=st.symbol;
      tf=st.timeframe;
     }
   bool isCustom=false;
   if(!SymbolExist(sym,isCustom))
     {
      ClearLines(m_bOut,LAB_BUILD_LINES);
      PutLine(m_bOut,LAB_BUILD_LINES,0,"No world chart yet: press BUILD WORLD first.",LAB_WARN);
      ChartRedraw(m_chart_id);
      return;
     }
   long cid=SW_FindOrOpenChart(sym,tf);
   if(cid>0)
     {
      SingleWorld_DrawMarkersOnChart(cid);
      ChartSetInteger(cid,CHART_BRING_TO_TOP,true);
     }
  }

//+------------------------------------------------------------------+
void CLabDialog::RefreshTest(void)
  {
   ClearLines(m_tOut,LAB_TEST_LINES);
   SWBuildResult st;
   int r=0;
   if(!SW_LoadState(st))
     {
      r=PutLine(m_tOut,LAB_TEST_LINES,r,"No world built yet.",LAB_WARN);
      PutLine(m_tOut,LAB_TEST_LINES,r,"Go to tab 1 and press BUILD WORLD first.",LAB_INK);
      return;
     }
   string from=TimeToString(st.worldFrom,TIME_DATE);
   string to  =TimeToString(st.worldTo+86400,TIME_DATE);
   r=PutLine(m_tOut,LAB_TEST_LINES,r,"Strategy Tester (Ctrl+R) - use EXACTLY these settings:",LAB_HEAD);
   r=PutLine(m_tOut,LAB_TEST_LINES,r,"",LAB_INK);
   r=PutLine(m_tOut,LAB_TEST_LINES,r," 1. Expert      the EA you want to test (.ex5)",LAB_INK);
   r=PutLine(m_tOut,LAB_TEST_LINES,r," 2. Symbol      "+st.symbol,LAB_GOOD);
   r=PutLine(m_tOut,LAB_TEST_LINES,r," 3. Timeframe   "+SW_TfName(st.timeframe),LAB_GOOD);
   r=PutLine(m_tOut,LAB_TEST_LINES,r," 4. Date        Custom period",LAB_INK);
   r=PutLine(m_tOut,LAB_TEST_LINES,r,"    From        "+from+"   (never earlier)",LAB_GOOD);
   r=PutLine(m_tOut,LAB_TEST_LINES,r,"    To          "+to,LAB_GOOD);
   r=PutLine(m_tOut,LAB_TEST_LINES,r," 5. Modelling   1 minute OHLC  (or Every tick)",LAB_INK);
   r=PutLine(m_tOut,LAB_TEST_LINES,r," 6. Press Start and wait for it to finish.",LAB_INK);
   r=PutLine(m_tOut,LAB_TEST_LINES,r,"",LAB_INK);
   r=PutLine(m_tOut,LAB_TEST_LINES,r," 7. Backtest tab > right-click > Report > Open XML",LAB_INK);
   r=PutLine(m_tOut,LAB_TEST_LINES,r,"    Save it with this EXACT name:",LAB_INK);
   r=PutLine(m_tOut,LAB_TEST_LINES,r,"        "+LAB_REPORT_FILE,LAB_BAD);
   r=PutLine(m_tOut,LAB_TEST_LINES,r,"    into this folder:",LAB_INK);
   string dir=TerminalInfoString(TERMINAL_DATA_PATH)+"\\MQL5\\Files\\";
   string parts[];
   int k=SW_Wrap(dir,LAB_WRAP-4,parts);
   for(int i=0;i<k;i++)
      r=PutLine(m_tOut,LAB_TEST_LINES,r,"    "+parts[i],LAB_HEAD);
   r=PutLine(m_tOut,LAB_TEST_LINES,r,"    (replace the old file when asked)",LAB_MUTED);
   r=PutLine(m_tOut,LAB_TEST_LINES,r,"",LAB_INK);
   r=PutLine(m_tOut,LAB_TEST_LINES,r," 8. Open tab 3 and press ANALYZE.",LAB_HEAD);
   r=PutLine(m_tOut,LAB_TEST_LINES,r,"",LAB_INK);
   if(st.isClone)
      PutLine(m_tOut,LAB_TEST_LINES,r,"NOTE: this is the DIAGNOSTIC CLONE (real data).",LAB_WARN);
   else
      PutLine(m_tOut,LAB_TEST_LINES,r,"Before From is real warm-up history, not the world.",LAB_MUTED);
  }

//+------------------------------------------------------------------+
color CLabDialog::HeadColor(const string head)
  {
   if(head==SW_V_ROBUST)
      return(C'25,135,84');
   if(head==SW_V_RISK)
      return(C'214,130,0');
   if(head==SW_V_NOEDGE)
      return(C'200,35,51');
   return(C'110,110,110');  // ERROR / nothing analysed yet
  }

//+------------------------------------------------------------------+
void CLabDialog::OnClickAnalyze(void)
  {
   m_delArmed=false;
   ClearLines(m_aOut,LAB_AN_LINES);
   PutLine(m_aOut,LAB_AN_LINES,0,"Reading "+LAB_REPORT_FILE+" ...",LAB_HEAD);
   ChartRedraw(m_chart_id);
   m_verdict.Reset();

   SWDeal deals[];
   string where,err,warn,expert;
   SWExtras extras;
   SW_ExtrasReset(extras);
   int nd=SW_ReadXlsxDeals(LAB_REPORT_FILE,deals,where,err,warn,expert,extras.eqDD);
   if(nd<=0)
     {
      m_verdict.takeawayHead="ERROR";
      m_verdict.error=err;
      ShowVerdict();
      return;
     }
//--- which symbol: the last built world, or the only symbol the report traded
   SWBuildResult st;
   string symbol=(SW_LoadState(st) ? st.symbol : "");
   string only;
   string traded=SW_TradedSymbols(deals,only);
   SWTrade trades[];
   double deposit=0;
   string note;
   if(symbol=="" || SW_BuildTradesFromDeals(deals,symbol,trades,deposit,note)==0)
     {
      if(only!="")
        {
         if(symbol!="" && only!=symbol)
            warn+=(warn=="" ? "" : " ")+"Report traded "+only+", not the last world "+symbol+".";
         symbol=only;
         SW_BuildTradesFromDeals(deals,symbol,trades,deposit,note);
        }
      else
        {
         m_verdict.takeawayHead="ERROR";
         m_verdict.error="No trades on "+(symbol=="" ? "the world symbol" : symbol)+" in the report. Symbols traded: "+
                         (traded=="" ? "none" : traded)+".";
         ShowVerdict();
         return;
        }
     }
   string source="tester report "+where+" | "+note;
   SWLimits lim;
   CurrentLimits(lim);
//--- spread / slippage sensitivity: what a price move is worth, and the spread the tester charged in this world
   extras.valuePerPrice=SW_ValuePerPrice(deals,symbol);
   extras.fixedPoints=m_extraPoints;
   extras.point=SymbolInfoDouble(symbol,SYMBOL_POINT);
   if(extras.point>0)
      extras.digits=(int)SymbolInfoInteger(symbol,SYMBOL_DIGITS);
   int nt=ArraySize(trades);
   if(nt>0)
     {
      datetime t0=trades[0].openTime,t1=trades[0].closeTime;
      for(int i=1;i<nt;i++)
        {
         if(trades[i].openTime<t0)
            t0=trades[i].openTime;
         if(trades[i].closeTime>t1)
            t1=trades[i].closeTime;
        }
      extras.spread=SW_TypicalSpread(symbol,(symbol==st.symbol ? st.timeframe : m_def.timeframe),t0,t1);
     }
   if(only=="" && extras.eqDD>=0)
      warn+=(warn=="" ? "" : " ")+"The report traded several symbols: floating drawdown covers all of them.";
   SingleWorld_EvaluateTradesTo(GetPointer(m_verdict),symbol,source,trades,deposit,m_mult,m_targetHits,expert,lim,extras);
   if(warn!="")
      m_verdict.AddWarning(warn);
   RefreshSeed();
   ShowVerdict();
  }

//+------------------------------------------------------------------+
//| Presentation page on its own chart + image export                |
//+------------------------------------------------------------------+
void CLabDialog::OnClickReport(void)
  {
   m_delArmed=false;
   int last=LAB_AN_LINES-1;
   if(!m_verdict.valid)
     {
      PutLine(m_aOut,LAB_AN_LINES,last,"Press ANALYZE first.",LAB_WARN);
      ChartRedraw(m_chart_id);
      return;
     }
   SWBuildResult st;
   bool haveState=SW_LoadState(st);
   bool isCustom=false;
   string sym=(SymbolExist(m_verdict.symbol,isCustom) ? m_verdict.symbol : m_def.sourceSymbol);
   ENUM_TIMEFRAMES tf=(haveState ? st.timeframe : m_def.timeframe);
   string err;
   if(!m_view.Render(GetPointer(m_verdict),st,sym,tf,err))
     {
      PutLine(m_aOut,LAB_AN_LINES,last,"Report failed: "+err,LAB_BAD);
      Print("SingleWorld Lab: report failed: ",err);
      ChartRedraw(m_chart_id);
      return;
     }
   string path;
   if(m_view.Save(path))
     {
      PutLine(m_aOut,LAB_AN_LINES,last,"Report open + saved: MQL5\\Files\\"+RV_IMAGE_FILE,LAB_GOOD);
      Print("SingleWorld Lab: report image saved to ",path);
     }
   else
      PutLine(m_aOut,LAB_AN_LINES,last,"Report open (image save failed)",LAB_WARN);
   ChartRedraw(m_chart_id);
  }

//+------------------------------------------------------------------+
//| Seed of the last world built (from the state file)               |
//+------------------------------------------------------------------+
void CLabDialog::RefreshSeed(void)
  {
   SWBuildResult st;
   if(SW_LoadState(st) && st.seed!=0)
      m_seedVal.Text(StringFormat("%I64u",st.seed));
   else
      m_seedVal.Text(st.isClone ? "clone (real data, no seed)" : "no world built yet");
  }

//+------------------------------------------------------------------+
//| Delete this test run's files. Two clicks: the first lists what   |
//| will go, the second (within 10 s) deletes it. The world (custom  |
//| symbol, events CSV, state/seed) is deliberately kept.            |
//+------------------------------------------------------------------+
void CLabDialog::OnClickDelete(void)
  {
   const int N=LAB_AN_LINES;
   if(!m_delArmed || TimeLocal()-m_delArmedAt>10)
     {
      m_delArmed=true;
      m_delArmedAt=TimeLocal();
      ClearLines(m_aOut,N);
      int r=0;
      r=PutLine(m_aOut,N,r,"DELETE THIS TEST RUN?  Click DELETE RUN again",LAB_BAD);
      r=PutLine(m_aOut,N,r,"within 10 seconds to delete:",LAB_BAD);
      r=PutLine(m_aOut,N,r,"  MQL5\\Files\\"+LAB_REPORT_FILE,LAB_INK);
      r=PutLine(m_aOut,N,r,"  MQL5\\Files\\"+SW_VERDICT_FILE+" (+ Common copy)",LAB_INK);
      r=PutLine(m_aOut,N,r,"  MQL5\\Files\\"+RV_IMAGE_FILE,LAB_INK);
      r=PutLine(m_aOut,N,r,"  the open report window and this verdict",LAB_INK);
      r++;
      r=PutLine(m_aOut,N,r,"Kept: the world (custom symbol, events, seed),",LAB_MUTED);
      PutLine(m_aOut,N,r,"so you can test another EA on it.",LAB_MUTED);
      ChartRedraw(m_chart_id);
      return;
     }
//--- confirmed
   m_delArmed=false;
   string names[4];
   bool   common[4];
   names[0]=LAB_REPORT_FILE;  common[0]=false;
   names[1]=SW_VERDICT_FILE;  common[1]=false;
   names[2]=SW_VERDICT_FILE;  common[2]=true;
   names[3]=RV_IMAGE_FILE;    common[3]=false;
   int missing=0;
   string failedList="";
   int deleted=DeleteFiles(names,common,4,missing,failedList);
   string failedParts[];
   int failed=(failedList=="" ? 0 : StringSplit(failedList,',',failedParts));
   bool closed=m_view.Close();
   m_verdict.Reset();
   m_banner.ColorBackground(C'235,235,235');
   m_bannerTxt.Text(" ");
   ClearLines(m_aOut,N);
   int r=0;
   r=PutLine(m_aOut,N,r,StringFormat("Test run deleted: %d file(s) removed%s.",deleted,
             (closed ? ", report window closed" : "")),(failed>0 ? LAB_WARN : LAB_GOOD));
   if(missing>0)
      r=PutLine(m_aOut,N,r,StringFormat("%d file(s) were already gone.",missing),LAB_MUTED);
   if(failed>0)
     {
      r=PutLine(m_aOut,N,r,"Could not delete: "+failedList,LAB_BAD);
      r=PutLine(m_aOut,N,r,"Close it in Excel or other programs, then retry.",LAB_BAD);
     }
   r++;
   PutLine(m_aOut,N,r,"The world is kept: run the next test (tab 2).",LAB_MUTED);
   PrintFormat("SingleWorld Lab: test run deleted (%d removed, %d missing, %d failed)",deleted,missing,failed);
   ChartRedraw(m_chart_id);
  }

//+------------------------------------------------------------------+
//| Delete files (MQL5\Files or Common\Files). Returns how many were |
//| deleted; missing = already gone; failedList = names not deleted  |
//+------------------------------------------------------------------+
int CLabDialog::DeleteFiles(const string &names[],const bool &common[],const int n,int &missing,string &failedList)
  {
   int deleted=0;
   missing=0;
   failedList="";
   for(int i=0;i<n;i++)
     {
      int flag=(common[i] ? FILE_COMMON : 0);
      if(!FileIsExist(names[i],flag))
        {
         missing++;
         continue;
        }
      ResetLastError();
      if(FileDelete(names[i],flag))
         deleted++;
      else
        {
         failedList+=(failedList=="" ? "" : ", ")+names[i];
         PrintFormat("SingleWorld Lab: could not delete %s%s (error %d)",(common[i] ? "Common\\Files\\" : ""),names[i],
                     GetLastError());
        }
     }
   return(deleted);
  }

//+------------------------------------------------------------------+
//| Remove the whole world: custom symbol (after closing its charts  |
//| and taking it out of Market Watch, which MT5 requires), world    |
//| files, and any test run. Two clicks, never a broker symbol.      |
//+------------------------------------------------------------------+
void CLabDialog::OnClickDeleteWorld(void)
  {
   const int N=LAB_BUILD_LINES;
//--- which world: the last one built, else the name in the field
   SWBuildResult st;
   bool haveState=SW_LoadState(st);
   string sym=(haveState ? st.symbol : m_eSymbol.Text());
   StringTrimLeft(sym);
   StringTrimRight(sym);
   bool isCustom=false;
   bool exists=(sym!="" && SymbolExist(sym,isCustom));
   if(exists && !isCustom)
     {
      m_delWorldArmed=false;
      ClearLines(m_bOut,N);
      PutLine(m_bOut,N,0,"'"+sym+"' is a broker symbol: it will never be deleted.",LAB_BAD);
      ChartRedraw(m_chart_id);
      return;
     }
//--- only delete a custom symbol this Lab created (marker), or the last world it built
   if(exists && SymbolInfoString(sym,SYMBOL_BASIS)!=SW_SYMBOL_MARK && !(haveState && st.symbol==sym))
     {
      m_delWorldArmed=false;
      ClearLines(m_bOut,N);
      PutLine(m_bOut,N,0,"'"+sym+"' was not created by SingleWorld Lab:",LAB_BAD);
      PutLine(m_bOut,N,1,"it will not be deleted.",LAB_BAD);
      ChartRedraw(m_chart_id);
      return;
     }
   if(!m_delWorldArmed || TimeLocal()-m_delWorldAt>10)
     {
      m_delWorldArmed=true;
      m_delWorldAt=TimeLocal();
      ClearLines(m_bOut,N);
      int r=0;
      r=PutLine(m_bOut,N,r,"DELETE THE WHOLE WORLD?  Click DELETE WORLD again",LAB_BAD);
      r=PutLine(m_bOut,N,r,"within 10 seconds to remove:",LAB_BAD);
      r=PutLine(m_bOut,N,r,"  custom symbol "+(exists ? sym+" + its charts" : "(none found)"),LAB_INK);
      r=PutLine(m_bOut,N,r,"  "+SW_EVENTS_FILE+" (+ Common copy)",LAB_INK);
      r=PutLine(m_bOut,N,r,"  "+SW_STATE_FILE+" (the saved seed)",LAB_INK);
      r=PutLine(m_bOut,N,r,"  the test run: "+LAB_REPORT_FILE+",",LAB_INK);
      r=PutLine(m_bOut,N,r,"  "+SW_VERDICT_FILE+", "+RV_IMAGE_FILE,LAB_INK);
      r++;
      PutLine(m_bOut,N,r,"This cannot be undone (note the seed to rebuild).",LAB_MUTED);
      ChartRedraw(m_chart_id);
      return;
     }
//--- confirmed
   m_delWorldArmed=false;
   m_delArmed=false;
   m_view.Close();
   string symMsg="no custom symbol found";
   bool symOk=true;
   if(exists)
     {
      //--- close every chart of the world (never the Lab's own chart, which is the real source symbol)
      int closedCharts=0;
      long id=ChartFirst();
      while(id>=0)
        {
         long next=ChartNext(id);
         if(ChartSymbol(id)==sym && id!=m_chart_id)
           {
            ChartClose(id);
            closedCharts++;
           }
         id=next;
        }
      //--- chart closing is asynchronous: retry until MT5 lets go of the symbol
      symOk=false;
      int err=0;
      for(int attempt=0;attempt<15 && !symOk;attempt++)
        {
         SymbolSelect(sym,false);
         ResetLastError();
         if(CustomSymbolDelete(sym))
            symOk=true;
         else
           {
            err=GetLastError();
            Sleep(200);
           }
        }
      symMsg=(symOk ? StringFormat("%s deleted (%d chart(s) closed)",sym,closedCharts)
                    : StringFormat("%s NOT deleted (error %d)",sym,err));
      if(!symOk)
         PrintFormat("SingleWorld Lab: CustomSymbolDelete(%s) failed, error %d",sym,err);
     }
//--- world + test-run files
   string names[7];
   bool   common[7];
   names[0]=SW_EVENTS_FILE;   common[0]=false;
   names[1]=SW_EVENTS_FILE;   common[1]=true;
   names[2]=SW_STATE_FILE;    common[2]=false;
   names[3]=LAB_REPORT_FILE;  common[3]=false;
   names[4]=SW_VERDICT_FILE;  common[4]=false;
   names[5]=SW_VERDICT_FILE;  common[5]=true;
   names[6]=RV_IMAGE_FILE;    common[6]=false;
   int missing=0;
   string failedList="";
   int deleted=DeleteFiles(names,common,7,missing,failedList);
//--- reset the dashboard
   m_verdict.Reset();
   m_banner.ColorBackground(C'235,235,235');
   m_bannerTxt.Text(" ");
   ClearLines(m_aOut,LAB_AN_LINES);
   RefreshSeed();
   RefreshTest();
   ClearLines(m_bOut,N);
   int r=0;
   r=PutLine(m_bOut,N,r,(symOk && failedList=="" ? "World removed." : "World partly removed."),
             (symOk && failedList=="" ? LAB_GOOD : LAB_WARN));
   r=PutLine(m_bOut,N,r,"  Symbol: "+symMsg,(symOk ? LAB_INK : LAB_BAD));
   r=PutLine(m_bOut,N,r,StringFormat("  Files:  %d deleted, %d already gone",deleted,missing),LAB_INK);
   if(failedList!="")
      r=PutWrapped(m_bOut,N,r,"  Could not delete: "+failedList+" (open in another program?)",LAB_BAD);
   if(!symOk)
      r=PutWrapped(m_bOut,N,r,"  Stop any running test on it, close its charts, then retry.",LAB_BAD);
   r++;
   PutLine(m_bOut,N,r,"Press BUILD WORLD to create a new one.",LAB_MUTED);
   PrintFormat("SingleWorld Lab: world removed: %s | files %d deleted, %d missing%s",symMsg,deleted,missing,
               (failedList=="" ? "" : " | failed: "+failedList));
   ChartRedraw(m_chart_id);
  }

//+------------------------------------------------------------------+
//| Benchmark profiles                                               |
//+------------------------------------------------------------------+
void CLabDialog::CurrentLimits(SWLimits &l)
  {
   SW_MakeLimits((ENUM_SW_RISK_PROFILE)m_cRisk.Value(),(ENUM_SW_EDGE_PROFILE)m_cEdge.Value(),m_custom,l);
  }

//--- benchmarks are applied at analysis time: re-judge the same report straight away
void CLabDialog::OnChangeProfile(void)
  {
   if(m_verdict.valid)
      OnClickAnalyze();
  }

//+------------------------------------------------------------------+
//| Build tab: put the last world's seed into the seed field         |
//+------------------------------------------------------------------+
void CLabDialog::OnClickLastSeed(void)
  {
   SWBuildResult st;
   ClearLines(m_bOut,LAB_BUILD_LINES);
   if(SW_LoadState(st) && st.seed!=0)
     {
      m_eSeed.Text(StringFormat("%I64u",st.seed));
      PutLine(m_bOut,LAB_BUILD_LINES,0,"Last world's seed loaded ("+st.symbol+").",LAB_GOOD);
      PutLine(m_bOut,LAB_BUILD_LINES,1,"Same seed + same settings = exactly the same world.",LAB_MUTED);
     }
   else
      PutLine(m_bOut,LAB_BUILD_LINES,0,"No previous world with a seed: build one first.",LAB_WARN);
   ChartRedraw(m_chart_id);
  }

//+------------------------------------------------------------------+
//| Copy the coverage advice into the Build tab                      |
//+------------------------------------------------------------------+
void CLabDialog::OnClickUseRec(void)
  {
   m_delArmed=false;
   int last=LAB_AN_LINES-1;
   if(!m_verdict.valid)
     {
      PutLine(m_aOut,LAB_AN_LINES,last,"Press ANALYZE first.",LAB_WARN);
      ChartRedraw(m_chart_id);
      return;
     }
   if(m_verdict.recSwans<=0 && m_verdict.recLookback<=0)
     {
      PutLine(m_aOut,LAB_AN_LINES,last,"Coverage already meets the targets: nothing to change.",LAB_GOOD);
      ChartRedraw(m_chart_id);
      return;
     }
   string what="";
   if(m_verdict.recSwans>0)
     {
      double pct=MathMin(m_verdict.recSwanPct,SW_MaxSwanPct(m_def.swanAftermath));
      m_eSwans.Text(DoubleToString(pct,1));
      what+=StringFormat("black swans %.1f%% (~%d shocks)",pct,m_verdict.recSwans);
     }
   if(m_verdict.recLookback>0)
     {
      m_eLookback.Text(IntegerToString(m_verdict.recLookback));
      what+=(what=="" ? "" : ", ")+StringFormat("lookback %d",m_verdict.recLookback);
     }
   ShowPage(0);
   ClearLines(m_bOut,LAB_BUILD_LINES);
   int r=0;
   r=PutLine(m_bOut,LAB_BUILD_LINES,r,"Recommended stress settings loaded:",LAB_HEAD);
   r=PutLine(m_bOut,LAB_BUILD_LINES,r,"  "+what,LAB_GOOD);
   r=PutLine(m_bOut,LAB_BUILD_LINES,r,StringFormat("  aim: ~%d shock hits, %d+ trades per regime",m_targetHits,
             SW_MIN_REGIME_TRADES),LAB_INK);
   r++;
   r=PutLine(m_bOut,LAB_BUILD_LINES,r,"Press BUILD WORLD, re-run the test (tab 2),",LAB_INK);
   PutLine(m_bOut,LAB_BUILD_LINES,r,"then ANALYZE again.",LAB_INK);
   ChartRedraw(m_chart_id);
  }

//+------------------------------------------------------------------+
void CLabDialog::ShowVerdict(void)
  {
   ClearLines(m_aOut,LAB_AN_LINES);
   string head=m_verdict.takeawayHead;
   m_banner.ColorBackground(HeadColor(head));
   m_bannerTxt.Text(head=="" ? " " : head);
   int r=0;
   const int N=LAB_AN_LINES;
   if(head=="ERROR")
     {
      Print("SingleWorld Lab: could not analyze ",LAB_REPORT_FILE,": ",m_verdict.error);
      r=PutLine(m_aOut,N,r,"Could not analyze the report:",LAB_BAD);
      r=PutWrapped(m_aOut,N,r,m_verdict.error,LAB_BAD);
      r++;
      r=PutLine(m_aOut,N,r,"Save the tester report as Open XML, named exactly",LAB_INK);
      r=PutLine(m_aOut,N,r,LAB_REPORT_FILE+", into MQL5\\Files (see tab 2).",LAB_INK);
      r++;
      r=PutLine(m_aOut,N,r,"Non-English terminal? Switch MT5 to English",LAB_MUTED);
      r=PutLine(m_aOut,N,r,"(View > Languages), save the report again.",LAB_MUTED);
      ChartRedraw(m_chart_id);
      return;
     }
//--- 1) the decision, in plain words (same rule text as the report banner)
   color dc=HeadColor(head);
   r=PutWrapped(m_aOut,N,r,m_verdict.decisionWhy,dc);
   for(int i=0;i<ArraySize(m_verdict.warnings);i++)
      r=PutWrapped(m_aOut,N,r,"! "+m_verdict.warnings[i],LAB_BAD);
//--- 2) risk: as tested and when resized (green only for a pass)
   string rk=StringFormat("RISK  as tested %s | at %g%% %s | at %g%% %s",(m_verdict.riskPassAt[0] ? "PASS" : "FAIL"),
                          m_verdict.lim.risk,(m_verdict.riskPassAt[1] ? "PASS" : "FAIL"),
                          m_verdict.lim.risk/2.0,(m_verdict.riskPassAt[2] ? "PASS" : "FAIL"));
   r=PutLine(m_aOut,N,r,rk,(m_verdict.riskPassAt[0] ? LAB_GOOD : LAB_BAD));
   r=PutLine(m_aOut,N,r,StringFormat("  loss/trade %s (max %.0f) | closed DD %s (max %.0f)",SW_BalPct(m_verdict.rk[0][0]),
             m_verdict.lim.risk,SW_BalPct(m_verdict.rk[1][0]),m_verdict.lim.dd),LAB_INK);
   string fl="  floating DD ";
   if(m_verdict.eqKnown)
      fl+=SW_BalPct(m_verdict.rk[4][0]);
   else
      fl+="not in report";
   fl+=StringFormat(" | %d losses in a row",m_verdict.lossStreak);
   r=PutLine(m_aOut,N,r,fl,LAB_INK);
//--- 3) edge: lot-size independent
   string ed="EDGE  ";
   bool notProven=false;
   for(int i=0;i<SW_EDGE_ROWS;i++)
      if(m_verdict.edState[i]==-1)
         notProven=true;
   ed+=(m_verdict.edgePass ? "PASS" : (notProven ? "NOT PROVEN" : "FAIL"))+" (same at any lot size)";
   r=PutLine(m_aOut,N,r,ed,(m_verdict.edgePass ? LAB_GOOD : LAB_BAD));
   for(int i=0;i<SW_EDGE_ROWS;i++)
      if(m_verdict.edState[i]!=1)
         r=PutLine(m_aOut,N,r,"  "+m_verdict.edName[i]+" "+m_verdict.edValue[i]+" | "+m_verdict.edLimit[i],
                   (m_verdict.edState[i]==0 ? LAB_BAD : LAB_MUTED));
//--- 4) why, biggest first
   if(ArraySize(m_verdict.reasons)>0)
     {
      r=PutLine(m_aOut,N,r,SW_WhyHeading(m_verdict.decision),LAB_HEAD);
      for(int i=0;i<MathMin(ArraySize(m_verdict.reasons),2);i++)
         r=PutWrapped(m_aOut,N,r,IntegerToString(i+1)+". "+m_verdict.reasons[i],LAB_INK);
     }
//--- 5) regimes (by type) and stress coverage
   r=PutLine(m_aOut,N,r,"REGIMES",LAB_HEAD);
   for(int i=0;i<ArraySize(m_verdict.regimes);i++)
     {
      bool thin=(m_verdict.regimes[i].trades>0 && m_verdict.regimes[i].trades<SW_MIN_REGIME_TRADES);
      color c=(m_verdict.regimes[i].net<0 && !thin ? LAB_BAD : (thin || m_verdict.regimes[i].trades==0 ? LAB_MUTED : LAB_INK));
      r=PutLine(m_aOut,N,r,StringFormat(" %-20s %3d tr %10s%s",m_verdict.regimes[i].label,m_verdict.regimes[i].trades,
                SW_Money(m_verdict.regimes[i].net),(thin ? "  too few" : "")),c);
     }
   r=PutWrapped(m_aOut,N,r,m_verdict.shockLine,LAB_HEAD);
   if(m_verdict.recSwans>0 || m_verdict.recLookback>0)
     {
      string rec=" -> rebuild with";
      if(m_verdict.recSwans>0)
         rec+=StringFormat(" %.1f%% black swans",MathMin(m_verdict.recSwanPct,SW_MaxSwanPct(m_def.swanAftermath)));
      if(m_verdict.recLookback>0)
         rec+=(m_verdict.recSwans>0 ? "," : "")+StringFormat(" ~%d lookback bars",m_verdict.recLookback);
      r=PutLine(m_aOut,N,r,rec+" (USE IN BUILD)",LAB_WARN);
     }
   if(r<N)
      PutLine(m_aOut,N,N-1,"OPEN REPORT for the full page | text: "+SW_VERDICT_FILE,LAB_MUTED);
   ChartRedraw(m_chart_id);
  }

#endif // SINGLEWORLD_LABDIALOG_MQH
//+------------------------------------------------------------------+
