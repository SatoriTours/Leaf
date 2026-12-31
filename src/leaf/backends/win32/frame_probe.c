// Read-only display cadence probes. Prefer DWM presentation timing, then the
// current mode of the window's monitor. Failures return 0 so the host can use
// its documented fallback without changing UI state.
#include "frame_probe.h"
#include <windows.h>
#include <dwmapi.h>
#include <wingdi.h>
#include <math.h>

static int32_t ratio_hz(uint32_t numerator, uint32_t denominator) {
  if(denominator==0 || numerator==0) return 0;
  double hz=(double)numerator/(double)denominator;
  if(!(hz>0.0 && hz<=2000.0)) return 0;
  int32_t rounded=(int32_t)floor(hz+0.5);
  return rounded>=1 ? rounded : 0;
}

int32_t leaf_frame_composition_refresh_hz(void) {
  HMODULE module=LoadLibraryW(L"dwmapi.dll");
  if(!module) return 0;
  typedef HRESULT (WINAPI *DwmGetCompositionTimingInfoFn)(HWND,DWM_TIMING_INFO*);
  DwmGetCompositionTimingInfoFn query=(DwmGetCompositionTimingInfoFn)
    (void*)GetProcAddress(module,"DwmGetCompositionTimingInfo");
  int32_t result=0;
  if(query) {
    DWM_TIMING_INFO timing;
    ZeroMemory(&timing,sizeof(timing));
    timing.cbSize=sizeof(timing);
    if(SUCCEEDED(query(NULL,&timing))) {
      result=ratio_hz(timing.rateRefresh.uiNumerator,timing.rateRefresh.uiDenominator);
      if(result==0) result=ratio_hz(timing.rateCompose.uiNumerator,timing.rateCompose.uiDenominator);
      if(result==0 && timing.qpcRefreshPeriod>0) {
        LARGE_INTEGER frequency;
        if(QueryPerformanceFrequency(&frequency) && frequency.QuadPart>0) {
          double hz=(double)frequency.QuadPart/(double)timing.qpcRefreshPeriod;
          if(hz>0.0 && hz<=2000.0) {
            int32_t rounded=(int32_t)floor(hz+0.5);
            if(rounded>=1) result=rounded;
          }
        }
      }
    }
  }
  FreeLibrary(module);
  return result;
}

int32_t leaf_frame_monitor_refresh_hz(void *window) {
  if(!window) return 0;
  HMONITOR monitor=MonitorFromWindow((HWND)window,MONITOR_DEFAULTTONEAREST);
  WCHAR device[CCHDEVICENAME];
  device[0]=0;
  if(monitor) {
    MONITORINFOEXW info;
    ZeroMemory(&info,sizeof(info));
    info.cbSize=sizeof(info);
    if(GetMonitorInfoW(monitor,(MONITORINFO*)&info)) {
      lstrcpynW(device,info.szDevice,CCHDEVICENAME);
    }
  }
  DEVMODEW mode;
  ZeroMemory(&mode,sizeof(mode));
  mode.dmSize=sizeof(mode);
  if(EnumDisplaySettingsW(device[0]?device:NULL,ENUM_CURRENT_SETTINGS,&mode)==0) return 0;
  if(mode.dmDisplayFrequency<=1) return 0;
  return (int32_t)mode.dmDisplayFrequency;
}
