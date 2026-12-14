/*
 * Copyright (c) 2006, Creative Labs Inc.
 * All rights reserved.
 * 
 * Redistribution and use in source and binary forms, with or without modification, are permitted provided
 * that the following conditions are met:
 * 
 *     * Redistributions of source code must retain the above copyright notice, this list of conditions and
 * 	     the following disclaimer.
 *     * Redistributions in binary form must reproduce the above copyright notice, this list of conditions
 * 	     and the following disclaimer in the documentation and/or other materials provided with the distribution.
 *     * Neither the name of Creative Labs Inc. nor the names of its contributors may be used to endorse or
 * 	     promote products derived from this software without specific prior written permission.
 * 
 * THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS" AND ANY EXPRESS OR IMPLIED
 * WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A
 * PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT OWNER OR CONTRIBUTORS BE LIABLE FOR
 * ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED
 * TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION)
 * HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING
 * NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE
 * POSSIBILITY OF SUCH DAMAGE.
 */

#include "aldlist.h"

/*
 * [ios] [audio] trace: device enumeration happens before the rest of the audio
 * code, so log straight to stderr with a flush after every line (the iOS
 * runtime redirects stderr into Documents/reVC_ios_log.txt).
 */
#ifdef IOS
#include <stdio.h>
#define ALDL_TRACE(...) do { fprintf(stderr, __VA_ARGS__); fputc('\n', stderr); fflush(stderr); } while (0)
#else
#define ALDL_TRACE(...) do { } while (0)
#endif

/*
 * Hard bounds for the raw alcGetString() device list: it must be a list of
 * single-NUL terminated names terminated by a double NUL. A NULL or malformed
 * list must never walk off the buffer inside this constructor.
 */
#define ALDL_MAX_LIST_BYTES 4096

#ifdef AUDIO_OAL
/* 
 * Init call
 */
ALDeviceList::ALDeviceList()
{
	char *devices = NULL;
	int index = 0;
	const unsigned int maxDevices = (unsigned int)(sizeof(aDeviceInfo) / sizeof(aDeviceInfo[0]));
	const char *defaultDeviceName = NULL;
	const char *actualDeviceName = NULL;

	// DeviceInfo vector stores, for each enumerated device, it's device name, selection status, spec version #, and extension support
	nNumOfDevices = 0;

	ALDL_TRACE("[ios] [audio] ALDeviceList: enter (enumExt=%d enumerateAll=%d)",
	           (int)alcIsExtensionPresent(NULL, "ALC_ENUMERATION_EXT"),
	           (int)alcIsExtensionPresent(NULL, "ALC_ENUMERATE_ALL_EXT"));

	defaultDeviceIndex = 0;
	filterIndex = 0;

	/*
	 * ALC_ALL_DEVICES_SPECIFIER belongs to ALC_ENUMERATE_ALL_EXT, which
	 * Apple's OpenAL.framework does not implement: there alcGetString()
	 * returns NULL and the old unconditional use crashed with a NULL
	 * dereference in the while loop below. Only ask for it when the runtime
	 * actually advertises the extension; otherwise use the base ALC 1.1
	 * specifiers that every implementation supports.
	 */
	if (alcIsExtensionPresent(NULL, "ALC_ENUMERATION_EXT")) {
		devices = alcIsExtensionPresent(NULL, "ALC_ENUMERATE_ALL_EXT") ?
			(char *)alcGetString(NULL, ALC_ALL_DEVICES_SPECIFIER) : NULL;
		if (devices == NULL) {
			ALDL_TRACE("[ios] [audio] ALDeviceList: ALC_ALL_DEVICES_SPECIFIER unavailable; using ALC_DEVICE_SPECIFIER");
			devices = (char *)alcGetString(NULL, ALC_DEVICE_SPECIFIER);
		}
		defaultDeviceName = alcIsExtensionPresent(NULL, "ALC_ENUMERATE_ALL_EXT") ?
			(char *)alcGetString(NULL, ALC_DEFAULT_ALL_DEVICES_SPECIFIER) : NULL;
		if (defaultDeviceName == NULL)
			defaultDeviceName = (char *)alcGetString(NULL, ALC_DEFAULT_DEVICE_SPECIFIER);
		
		ALDL_TRACE("[ios] [audio] ALDeviceList: alcGetString devices=%p default=%p",
		           (void *)devices, (void *)defaultDeviceName);

		/* An empty static list keeps the walk below a no-op (never dereference NULL). */
		static char emptyDeviceList[] = "";
		if (devices == NULL || devices[0] == '\0') {
			ALDL_TRACE("[ios] [audio] ALDeviceList: NULL/empty device list; default device fallback");
			devices = emptyDeviceList;
		}
		if (defaultDeviceName == NULL || defaultDeviceName[0] == '\0')
			defaultDeviceName = devices;

		size_t listBytes = 0;
		index = 0;
		// go through device list (each device terminated with a single NULL, list terminated with double NULL)
		while (*devices != '\0') {
			size_t nameLen = strlen(devices);
			listBytes += nameLen + 1;
			/* Bound both the walk over the raw list and the aDeviceInfo array. */
			if (listBytes > ALDL_MAX_LIST_BYTES || nNumOfDevices >= maxDevices) {
				ALDL_TRACE("[ios] [audio] ALDeviceList: device list truncated (entries=%d bytes=%d)",
				           (int)nNumOfDevices, (int)listBytes);
				break;
			}
			if (strcmp(defaultDeviceName, devices) == 0) {
				defaultDeviceIndex = index;
			}
			ALCdevice *device = alcOpenDevice(devices);
			ALDL_TRACE("[ios] [audio] ALDeviceList: alcOpenDevice(\"%s\") -> %p", devices, (void *)device);
			if (device) {
				ALCcontext *context = alcCreateContext(device, NULL);
				if (context) {
					alcMakeContextCurrent(context);
					// if new actual device name isn't already in the list, then add it...
					actualDeviceName = alcGetString(device, ALC_ALL_DEVICES_SPECIFIER);
					if ((actualDeviceName == NULL) || (strlen(actualDeviceName) == 0))
						actualDeviceName = alcGetString(device, ALC_DEVICE_SPECIFIER);
					if ((actualDeviceName == NULL) || (strlen(actualDeviceName) == 0)) {
						/* Neither specifier named the open device: use the enumerated one. */
						actualDeviceName = devices;
					}
					if ((actualDeviceName != NULL) && (strlen(actualDeviceName) > 0)) {
						ALDEVICEINFO &ALDeviceInfo = aDeviceInfo[nNumOfDevices++];
						ALDeviceInfo.bSelected = true;
						ALDeviceInfo.SetName(actualDeviceName);
						alcGetIntegerv(device, ALC_MAJOR_VERSION, sizeof(int), &ALDeviceInfo.iMajorVersion);
						alcGetIntegerv(device, ALC_MINOR_VERSION, sizeof(int), &ALDeviceInfo.iMinorVersion);

						// Check for ALC Extensions
						if (alcIsExtensionPresent(device, "ALC_EXT_CAPTURE") == AL_TRUE)
							ALDeviceInfo.Extensions |= ADEXT_EXT_CAPTURE;
						if (alcIsExtensionPresent(device, "ALC_EXT_EFX") == AL_TRUE)
							ALDeviceInfo.Extensions |= ADEXT_EXT_EFX;

						// Check for AL Extensions
						if (alIsExtensionPresent("AL_EXT_OFFSET") == AL_TRUE)
							ALDeviceInfo.Extensions |= ADEXT_EXT_OFFSET;

						if (alIsExtensionPresent("AL_EXT_LINEAR_DISTANCE") == AL_TRUE)
							ALDeviceInfo.Extensions |= ADEXT_EXT_LINEAR_DISTANCE;
						if (alIsExtensionPresent("AL_EXT_EXPONENT_DISTANCE") == AL_TRUE)
							ALDeviceInfo.Extensions |= ADEXT_EXT_EXPONENT_DISTANCE;
						
						if (alIsExtensionPresent("EAX2.0") == AL_TRUE)
							ALDeviceInfo.Extensions |= ADEXT_EAX2;
						if (alIsExtensionPresent("EAX3.0") == AL_TRUE)
							ALDeviceInfo.Extensions |= ADEXT_EAX3;
						if (alIsExtensionPresent("EAX4.0") == AL_TRUE)
							ALDeviceInfo.Extensions |= ADEXT_EAX4;
						if (alIsExtensionPresent("EAX5.0") == AL_TRUE)
							ALDeviceInfo.Extensions |= ADEXT_EAX5;

						if (alIsExtensionPresent("EAX-RAM") == AL_TRUE)
							ALDeviceInfo.Extensions |= ADEXT_EAX_RAM;

						// Get Source Count
						ALDeviceInfo.uiSourceCount = GetMaxNumSources();
						ALDL_TRACE("[ios] [audio] ALDeviceList: device %d \"%s\" sources=%u",
						           (int)(nNumOfDevices - 1), actualDeviceName, ALDeviceInfo.uiSourceCount);
					}
					alcMakeContextCurrent(NULL);
					alcDestroyContext(context);
				}
				alcCloseDevice(device);
			}
			devices += nameLen + 1;
			index += 1;
		}
	}

	ResetFilters();

	/* Keep the default index inside the entries that were actually added. */
	if (nNumOfDevices == 0) {
		defaultDeviceIndex = 0;
	} else if (defaultDeviceIndex < 0 || (unsigned int)defaultDeviceIndex >= nNumOfDevices) {
		ALDL_TRACE("[ios] [audio] ALDeviceList: default index %d out of range (devices=%d); using 0",
		           defaultDeviceIndex, (int)nNumOfDevices);
		defaultDeviceIndex = 0;
	}

	ALDL_TRACE("[ios] [audio] ALDeviceList: done devices=%d defaultIndex=%d",
	           (int)nNumOfDevices, defaultDeviceIndex);
}

/* 
 * Exit call
 */
ALDeviceList::~ALDeviceList()
{
}

/*
 * Returns the number of devices in the complete device list
 */
unsigned int ALDeviceList::GetNumDevices()
{
	return nNumOfDevices;
}

/* 
 * Returns the device name at an index in the complete device list
 */
const char * ALDeviceList::GetDeviceName(unsigned int index)
{
	if (index < GetNumDevices())
		return aDeviceInfo[index].strDeviceName;
	else
		return NULL;
}

/*
 * Returns the major and minor version numbers for a device at a specified index in the complete list
 */
void ALDeviceList::GetDeviceVersion(unsigned int index, int *major, int *minor)
{
	if (index < GetNumDevices()) {
		if (major)
			*major = aDeviceInfo[index].iMajorVersion;
		if (minor)
			*minor = aDeviceInfo[index].iMinorVersion;
	}
	return;
}

/*
 * Returns the maximum number of Sources that can be generate on the given device
 */
unsigned int ALDeviceList::GetMaxNumSources(unsigned int index)
{
	if (index < GetNumDevices())
		return aDeviceInfo[index].uiSourceCount;
	else
		return 0;
}

/*
 * Checks if the extension is supported on the given device
 */
bool ALDeviceList::IsExtensionSupported(int index, unsigned short ext)
{
	if (index < 0 || (unsigned int)index >= GetNumDevices())
		return false;

	return !!(aDeviceInfo[index].Extensions & ext);
}

/*
 * returns the index of the default device in the complete device list
 */
int ALDeviceList::GetDefaultDevice()
{
	if (nNumOfDevices == 0)
		return 0;
	if (defaultDeviceIndex < 0 || (unsigned int)defaultDeviceIndex >= nNumOfDevices)
		return 0;

	return defaultDeviceIndex;
}

/* 
 * Deselects devices which don't have the specified minimum version
 */
void ALDeviceList::FilterDevicesMinVer(int major, int minor)
{
	int dMajor, dMinor;
	for (unsigned int i = 0; i < nNumOfDevices; i++) {
		GetDeviceVersion(i, &dMajor, &dMinor);
		if ((dMajor < major) || ((dMajor == major) && (dMinor < minor))) {
			aDeviceInfo[i].bSelected = false;
		}
	}
}

/* 
 * Deselects devices which don't have the specified maximum version
 */
void ALDeviceList::FilterDevicesMaxVer(int major, int minor)
{
	int dMajor, dMinor;
	for (unsigned int i = 0; i < nNumOfDevices; i++) {
		GetDeviceVersion(i, &dMajor, &dMinor);
		if ((dMajor > major) || ((dMajor == major) && (dMinor > minor))) {
			aDeviceInfo[i].bSelected = false;
		}
	}
}

/*
 * Deselects device which don't support the given extension name
 */
void
ALDeviceList::FilterDevicesExtension(unsigned short ext)
{
	for (unsigned int i = 0; i < nNumOfDevices; i++) {
		if (!IsExtensionSupported(i, ext))
			aDeviceInfo[i].bSelected = false;
	}
}

/*
 * Resets all filtering, such that all devices are in the list
 */
void ALDeviceList::ResetFilters()
{
	for (unsigned int i = 0; i < GetNumDevices(); i++) {
		aDeviceInfo[i].bSelected = true;
	}
	filterIndex = 0;
}

/*
 * Gets index of first filtered device
 */
int ALDeviceList::GetFirstFilteredDevice()
{
	unsigned int i;

	for (i = 0; i < GetNumDevices(); i++) {
		if (aDeviceInfo[i].bSelected == true) {
			break;
		}
	}
	filterIndex = i + 1;
	return i;
}

/*
 * Gets index of next filtered device
 */
int ALDeviceList::GetNextFilteredDevice()
{
	unsigned int i;

	for (i = filterIndex; i < GetNumDevices(); i++) {
		if (aDeviceInfo[i].bSelected == true) {
			break;
		}
	}
	filterIndex = i + 1;
	return i;
}

/*
 * Internal function to detemine max number of Sources that can be generated
 */
unsigned int ALDeviceList::GetMaxNumSources()
{
	ALuint uiSources[256];
	unsigned int iSourceCount = 0;

	// Clear AL Error Code
	alGetError();

	// Generate up to 256 Sources, checking for any errors
	for (iSourceCount = 0; iSourceCount < 256; iSourceCount++)
	{
		alGenSources(1, &uiSources[iSourceCount]);
		if (alGetError() != AL_NO_ERROR)
			break;
	}

	// Release the Sources
	alDeleteSources(iSourceCount, uiSources);
	if (alGetError() != AL_NO_ERROR)
	{
		for (unsigned int i = 0; i < 256; i++)
		{
			alDeleteSources(1, &uiSources[i]);
		}
	}

	return iSourceCount;
}
#endif
