#include "common.h"


#include <stdio.h>
#include <math.h>
#include <ctype.h>
#include <string.h>

#include "rwcore.h"

#include "skeleton.h"
#include "platform.h"
#include "main.h"
#include "MemoryHeap.h"

static RwBool               DefaultVideoMode = TRUE;

RsGlobalType                RsGlobal;

#ifdef _WIN32
RwUInt32    
#else
double
#endif
RsTimer(void)
{
	return psTimer();
}


/*
 *****************************************************************************
 */
void
RsCameraShowRaster(RwCamera * camera)
{
	psCameraShowRaster(camera);

	return;
}

/*
 *****************************************************************************
 */
RwBool
RsCameraBeginUpdate(RwCamera * camera)
{
	return psCameraBeginUpdate(camera);
}

/*
 *****************************************************************************
 */
RwImage*
RsGrabScreen(RwCamera *camera)
{
	return psGrabScreen(camera);
}

/*
 *****************************************************************************
 */
RwBool
RsRegisterImageLoader(void)
{
	return TRUE;
}

/*
 *****************************************************************************
 */
static              RwBool
RsSetDebug(void)
{
	return TRUE;
}

/*
 *****************************************************************************
 */
void
RsMouseSetPos(RwV2d * pos)
{
	psMouseSetPos(pos);

	return;
}

/*
 *****************************************************************************
 */
RwBool
RsSelectDevice(void)
{
	return psSelectDevice();
}

/*
 *****************************************************************************
 */
RwBool
RsInputDeviceAttach(RsInputDeviceType inputDevice,
					RsInputEventHandler inputEventHandler)
{
	switch (inputDevice)
	{
		case rsKEYBOARD:
			{
				RsGlobal.keyboard.inputEventHandler = inputEventHandler;
				RsGlobal.keyboard.used = TRUE;
				break;
			}
		case rsMOUSE:
			{
				RsGlobal.mouse.inputEventHandler = inputEventHandler;
				RsGlobal.mouse.used = TRUE;
				break;
			}
		case rsPAD:
			{
				RsGlobal.pad.inputEventHandler = inputEventHandler;
				RsGlobal.pad.used = TRUE;
				break;
			}
		default:
			{
				return FALSE;
			}
	}

	return TRUE;
}


/*
 *****************************************************************************
 */
static RwBool
rsCommandLine(RwChar *arg)
{
	RsEventHandler(rsFILELOAD, arg);

	return TRUE;
}


/*
 *****************************************************************************
 */
static RwBool
rsPreInitCommandLine(RwChar *arg)
{
	if( !strcmp(arg, RWSTRING("-vms")) )
	{
		DefaultVideoMode = FALSE;

		return TRUE;
	}
#ifndef MASTER
	if (!strcmp(arg, RWSTRING("-animviewer")))
	{
		gbModelViewer = TRUE;

		return TRUE;
	}
#endif
	return FALSE;
}

/*
 *****************************************************************************
 */
RsEventStatus
RsKeyboardEventHandler(RsEvent event, void *param)
{
	if (RsGlobal.keyboard.used)
	{
		return RsGlobal.keyboard.inputEventHandler(event, param);
	}

	return rsEVENTNOTPROCESSED;
}

/*
 *****************************************************************************
 */
RsEventStatus
RsPadEventHandler(RsEvent event, void *param)
{
	if (RsGlobal.pad.used)
	{
		return RsGlobal.pad.inputEventHandler(event, param);
	}

	return rsEVENTNOTPROCESSED;
}

/*
 *****************************************************************************
 */
RsEventStatus
RsEventHandler(RsEvent event, void *param)
{
	RsEventStatus       result;
	RsEventStatus       es;
  
	/*
	 * Give the application an opportunity to override any events...
	 */
	es = AppEventHandler(event, param);

	/*
	 * We never allow the app to replace the quit behaviour,
	 * only to intercept...
	 */
	if (event == rsQUITAPP)
	{
		/*
		 * Set the flag which causes the event loop to exit...
		 */
		RsGlobal.quit = TRUE;
	}

	if (es == rsEVENTNOTPROCESSED)
	{
		switch (event)
		{
			case rsSELECTDEVICE:
				result =
					(RsSelectDevice()? rsEVENTPROCESSED : rsEVENTERROR);
				break;

			case rsCOMMANDLINE:
				result = (rsCommandLine((RwChar *) param) ?
						  rsEVENTPROCESSED : rsEVENTERROR);
				break;
			case rsPREINITCOMMANDLINE:
				result = (rsPreInitCommandLine((RwChar *) param) ?
						  rsEVENTPROCESSED : rsEVENTERROR);
				break;
			case rsINITDEBUG:
				result =
					(RsSetDebug()? rsEVENTPROCESSED : rsEVENTERROR);
				break;

			case rsREGISTERIMAGELOADER:
				result = (RsRegisterImageLoader()?
						  rsEVENTPROCESSED : rsEVENTERROR);
				break;

			case rsRWTERMINATE:
				RsRwTerminate();
				result = (rsEVENTPROCESSED);
				break;

			case rsRWINITIALIZE:
				result = (RsRwInitialize(param) ?
						  rsEVENTPROCESSED : rsEVENTERROR);
				break;

			case rsTERMINATE:
				RsTerminate();
				result = (rsEVENTPROCESSED);
				break;

			case rsINITIALIZE:
				result =
					(RsInitialize()? rsEVENTPROCESSED : rsEVENTERROR);
				break;

			default:
				result = (es);
				break;

		}
	}
	else
	{
		result = (es);
	}

	return result;
}

/*
 *****************************************************************************
 */
void
RsRwTerminate(void)
{
	/* Close RenderWare */

	RwEngineStop();
	RwEngineClose();
	RwEngineTerm();

	return;
}

/*
 *****************************************************************************
 */
#ifdef IOS
// Fine-grained RenderWare init tracing. stderr is redirected to
// <Documents>/reVC_ios_log.txt by src/skel/ios.mm and flushed per line, so the
// last line in the log identifies the call/branch that crashed.
#define RS_RWINIT_TRACE(...)					\
	do {							\
		fprintf(stderr, "[ios] [rwinit] " __VA_ARGS__);	\
		fputc('\n', stderr);				\
		fflush(stderr);					\
	} while (0)
#else
#define RS_RWINIT_TRACE(...) do { } while (0)
#endif

RwBool
RsRwInitialize(void *displayID)
{
	RwEngineOpenParams  openParams;

	RS_RWINIT_TRACE("RsRwInitialize: enter (displayID=%p)", displayID);

#if defined(IOS) && defined(RW_GL3)
	// RwEngineOpen() in src/fakerw/fake.cpp treats displayID as a pointer to
	// rw::EngineOpenParams, so the platform layer has to supply one. Log the
	// fields the GL3 device will copy into its globals.
	if (displayID != nil)
	{
		rw::EngineOpenParams *engineParams = (rw::EngineOpenParams *)displayID;
		RS_RWINIT_TRACE("  EngineOpenParams: window=%p size=%dx%d title=%s",
			engineParams->window,
			engineParams->width,
			engineParams->height,
			engineParams->windowtitle != nil ? engineParams->windowtitle : "(null)");
	}
	else
	{
		RS_RWINIT_TRACE("  WARNING: displayID is NULL; RwEngineOpen would dereference NULL!");
	}
#endif

	/*
	 * Start RenderWare...
	 */
	RS_RWINIT_TRACE("  step 1: RwEngineInit(memFuncs=%p, flags=0, arena=%u)",
		(void *)psGetMemoryFunctions(), (unsigned)rsRESOURCESDEFAULTARENASIZE);
	if (!RwEngineInit(psGetMemoryFunctions(), 0, rsRESOURCESDEFAULTARENASIZE))
	{
		RS_RWINIT_TRACE("  FAILED: RwEngineInit");
		return (FALSE);
	}
	RS_RWINIT_TRACE("  step 1: RwEngineInit OK");

	/*
	 * Install any platform specific file systems...
	 */
	RS_RWINIT_TRACE("  step 2: psInstallFileSystem()");
	psInstallFileSystem();
	RS_RWINIT_TRACE("  step 2: psInstallFileSystem OK");
	
	/*
	 * Initialize debug message handling...
	 */
	RS_RWINIT_TRACE("  step 3: RsEventHandler(rsINITDEBUG)");
	RsEventHandler(rsINITDEBUG, nil);
	RS_RWINIT_TRACE("  step 3: rsINITDEBUG OK");

	/*
	 * Attach all plugins...
	 */
	RS_RWINIT_TRACE("  step 4: RsEventHandler(rsPLUGINATTACH)");
	if (RsEventHandler(rsPLUGINATTACH, nil) == rsEVENTERROR)
	{
		RS_RWINIT_TRACE("  FAILED: rsPLUGINATTACH");
		return (FALSE);
	}
	RS_RWINIT_TRACE("  step 4: rsPLUGINATTACH OK");

	/*
	 * Attach input devices...
	 */
	RS_RWINIT_TRACE("  step 5: RsEventHandler(rsINPUTDEVICEATTACH)");
	if (RsEventHandler(rsINPUTDEVICEATTACH, nil) == rsEVENTERROR)
	{
		RS_RWINIT_TRACE("  FAILED: rsINPUTDEVICEATTACH");
		return (FALSE);
	}
	RS_RWINIT_TRACE("  step 5: rsINPUTDEVICEATTACH OK");
	
	openParams.displayID = displayID;
	RS_RWINIT_TRACE("  step 6: RwEngineOpen(displayID=%p)", openParams.displayID);
	if (!RwEngineOpen(&openParams))
	{
		RS_RWINIT_TRACE("  FAILED: RwEngineOpen");
		RwEngineTerm();
		return (FALSE);
	}
	RS_RWINIT_TRACE("  step 6: RwEngineOpen OK");

	RS_RWINIT_TRACE("  step 7: RsEventHandler(rsSELECTDEVICE)");
	if (RsEventHandler(rsSELECTDEVICE, displayID) == rsEVENTERROR)
	{
		RS_RWINIT_TRACE("  FAILED: rsSELECTDEVICE");
		RwEngineClose();
		RwEngineTerm();
		return (FALSE);
	}
	RS_RWINIT_TRACE("  step 7: rsSELECTDEVICE OK");

	RS_RWINIT_TRACE("  step 8: RwEngineStart()");
	if (!RwEngineStart())
	{
		RS_RWINIT_TRACE("  FAILED: RwEngineStart");
		RwEngineClose();
		RwEngineTerm();
		return (FALSE);
	}
	RS_RWINIT_TRACE("  step 8: RwEngineStart OK");

	/*
	 * Register loaders for an image with a particular file extension...
	 */
	RS_RWINIT_TRACE("  step 9: RsEventHandler(rsREGISTERIMAGELOADER)");
	RsEventHandler(rsREGISTERIMAGELOADER, nil);
	RS_RWINIT_TRACE("  step 9: rsREGISTERIMAGELOADER OK");

	RS_RWINIT_TRACE("  step 10: psNativeTextureSupport()");
	psNativeTextureSupport();
	RS_RWINIT_TRACE("  step 10: psNativeTextureSupport OK");

	RS_RWINIT_TRACE("  step 11: RwTextureSetAutoMipmapping(TRUE)/SetMipmapping(FALSE)");
	RwTextureSetAutoMipmapping(TRUE);
	RwTextureSetMipmapping(FALSE);
	RS_RWINIT_TRACE("  step 11: texture mipmap setup OK");

	RS_RWINIT_TRACE("RsRwInitialize: done");
	return TRUE;
}

/*
 *****************************************************************************
 */
void
RsTerminate(void)
{
	psTerminate();

	return;
}

/*
 *****************************************************************************
 */
RwBool
RsInitialize(void)
{
	/*
	 * Initialize Platform independent data...
	 */
	RwBool              result;

	RsGlobal.appName = RWSTRING("GTA: Vice City");
	RsGlobal.maximumWidth = DEFAULT_SCREEN_WIDTH;
	RsGlobal.maximumHeight = DEFAULT_SCREEN_HEIGHT;
	RsGlobal.width = DEFAULT_SCREEN_WIDTH;
	RsGlobal.height = DEFAULT_SCREEN_HEIGHT;
	
	RsGlobal.maxFPS = 30;
	 
	RsGlobal.quit = FALSE;

	/* setup the keyboard */
	RsGlobal.keyboard.inputDeviceType = rsKEYBOARD;
	RsGlobal.keyboard.inputEventHandler = nil;
	RsGlobal.keyboard.used = FALSE;

	/* setup the mouse */
	RsGlobal.mouse.inputDeviceType = rsMOUSE;
	RsGlobal.mouse.inputEventHandler = nil;
	RsGlobal.mouse.used = FALSE;

	/* setup the pad */
	RsGlobal.pad.inputDeviceType = rsPAD;
	RsGlobal.pad.inputEventHandler = nil;
	RsGlobal.pad.used = FALSE;

	result = psInitialize();

	return result;
}
