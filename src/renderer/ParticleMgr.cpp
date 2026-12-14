#include "common.h"

#include "main.h"
#include "FileMgr.h"
#include "ParticleMgr.h"

cParticleSystemMgr mod_ParticleSystemManager;

const char *ParticleFilename = "PARTICLE.CFG";

cParticleSystemMgr::cParticleSystemMgr()
{
	memset(this, 0, sizeof(*this));
}

void cParticleSystemMgr::Initialise()
{
	LoadParticleData();
	
	for ( int32 i = 0; i < MAX_PARTICLES; i++ )
		m_aParticles[i].m_pParticles = nil;
}

void cParticleSystemMgr::LoadParticleData()
{
	CFileMgr::SetDir("DATA");
	ssize_t fileSize = CFileMgr::LoadFile(ParticleFilename, work_buff, ARRAY_SIZE(work_buff), "r");
	CFileMgr::SetDir("");
	
	// The parser below walks work_buff line by line and copies each line into the
	// fixed `line[500]` stack buffer. It must never look past the bytes that were
	// actually loaded: work_buff is a shared global, so a missing/empty
	// PARTICLE.CFG leaves stale data from whichever file was read last, and the
	// PC data files use CRLF while iOS text mode (mode "r") does *not* translate
	// "\r\n" into "\n". The old `while(*lineEnd != '\n')` walk (unbounded) followed
	// by `strncpy(line, ..., lineLength)` into `line[500]` therefore ran off the
	// buffer and smashed the stack: the observed arm64 SIGBUS (BUS_ADRALN, pc in
	// libsystem_platform's strncpy/memcpy) right after the CParticle::Initialise
	// trace line. Bound everything to the loaded length and guard the stack copy.
	if (fileSize <= 0) {
#ifdef IOS
		fprintf(stderr, "[ios] [init] ParticleMgr: DATA/%s missing/empty (ret %d); skipping the particle config\n",
		        ParticleFilename, (int)fileSize);
		fflush(stderr);
#endif
		work_buff[0] = '\0';
		return;
	}

	int32 dataLength = (int32)fileSize;
	if (dataLength > (int32)ARRAY_SIZE(work_buff) - 1)
		dataLength = (int32)ARRAY_SIZE(work_buff) - 1;
	work_buff[dataLength] = '\0';

	tParticleSystemData *entry = nil;
	int32 type = PARTICLE_FIRST;
	
	char *lineStart = (char *)work_buff;
	char *bufEnd = (char *)work_buff + dataLength;
	char *lineEnd;
	
	char line[500];
	char delims[4];

	// Bounded by the loaded data, not by an assumed terminating '\n'.
	while ( lineStart < bufEnd )
	{
		// Find the end of this line. *lineEnd is dereferenced only while it is
		// still inside [work_buff, work_buff + dataLength).
		lineEnd = lineStart;
		while ( lineEnd < bufEnd && *lineEnd != '\n' )
			++lineEnd;
		
		int32 lineLength = lineEnd - lineStart;
		// Drop a trailing CR so CRLF files terminate on ";the end" like LF ones.
		if ( lineLength > 0 && lineStart[lineLength - 1] == '\r' )
			--lineLength;
		// The stack buffer is fixed at 500 bytes; clamp instead of overflowing it.
		if ( lineLength >= (int32)sizeof(line) )
			lineLength = (int32)sizeof(line) - 1;

		memcpy(line, lineStart, lineLength);
		
		line[lineLength] = '\0';
		
		// Advance past this line (and its newline) before any possible break.
		lineStart = (lineEnd < bufEnd) ? lineEnd + 1 : bufEnd;

		if ( !strcmp(line, ";the end") )
			break;
		
		if ( *line != ';' )
		{
			int32 param = CFG_PARAM_FIRST;

			strcpy(delims, " \t");
			
			char *value = strtok(line, delims);
			
			// A blank/whitespace-only line yields no token. The old ASSERT was
			// compiled out in release, so feeding NULL to the parser (e.g. into
			// strcpy for the type name) was a real NULL dereference.
			if ( value != nil )
			do
			{	
				// Numeric fields need a current entry; skip them if the file put
				// values before any type name (or after we ran out of slots)
				// instead of dereferencing a NULL entry / writing out of bounds.
				if ( entry == nil && param != CFG_PARAM_PARTICLE_TYPE_NAME )
				{
					// nothing to store this token into
				}
				else
				switch ( param )
				{
					case CFG_PARAM_PARTICLE_TYPE_NAME:
						if ( type >= MAX_PARTICLES )
						{
							// More particle types than we have slots: drop the
							// rest instead of indexing m_aParticles out of bounds.
							entry = nil;
							break;
						}
						entry = &m_aParticles[type];
						entry->m_Type = (tParticleType)type++;
						strncpy(entry->m_aName, value, sizeof(entry->m_aName) - 1);
						entry->m_aName[sizeof(entry->m_aName) - 1] = '\0';
						break;

					case CFG_PARAM_RENDER_COLOURING_R:
						entry->m_RenderColouring.red = atoi(value);
						break;

					case CFG_PARAM_RENDER_COLOURING_G:
						entry->m_RenderColouring.green = atoi(value);
						break;

					case CFG_PARAM_RENDER_COLOURING_B:
						entry->m_RenderColouring.blue = atoi(value);
						break;

					case CFG_PARAM_INITIAL_COLOR_VARIATION:
						entry->m_InitialColorVariation = Min(atoi(value), 100);
						break;

					case CFG_PARAM_FADE_DESTINATION_COLOR_R:
						entry->m_FadeDestinationColor.red = atoi(value);
						break;

					case CFG_PARAM_FADE_DESTINATION_COLOR_G:
						entry->m_FadeDestinationColor.green = atoi(value);
						break;

					case CFG_PARAM_FADE_DESTINATION_COLOR_B:
						entry->m_FadeDestinationColor.blue = atoi(value);
						break;

					case CFG_PARAM_COLOR_FADE_TIME:
						entry->m_ColorFadeTime = atoi(value);
						break;

					case CFG_PARAM_DEFAULT_INITIAL_RADIUS:
						entry->m_fDefaultInitialRadius = atof(value);
						break;

					case CFG_PARAM_EXPANSION_RATE:
						entry->m_fExpansionRate = atof(value);
						break;

					case CFG_PARAM_INITIAL_INTENSITY:
						entry->m_nFadeToBlackInitialIntensity = atoi(value);
						break;

					case CFG_PARAM_FADE_TIME:
						entry->m_nFadeToBlackTime = atoi(value);
						break;

					case CFG_PARAM_FADE_AMOUNT:
						entry->m_nFadeToBlackAmount = atoi(value);
						break;

					case CFG_PARAM_INITIAL_ALPHA_INTENSITY:
						entry->m_nFadeAlphaInitialIntensity = atoi(value);
						break;

					case CFG_PARAM_FADE_ALPHA_TIME:
						entry->m_nFadeAlphaTime = atoi(value);
						break;

					case CFG_PARAM_FADE_ALPHA_AMOUNT:
						entry->m_nFadeAlphaAmount = atoi(value);
						break;

					case CFG_PARAM_INITIAL_ANGLE:
						entry->m_nZRotationInitialAngle = atoi(value);
						break;

					case CFG_PARAM_CHANGE_TIME:
						entry->m_nZRotationChangeTime = atoi(value);
						break;

					case CFG_PARAM_ANGLE_CHANGE_AMOUNT:
						entry->m_nZRotationAngleChangeAmount = atoi(value);
						break;

					case CFG_PARAM_INITIAL_Z_RADIUS:
						entry->m_fInitialZRadius = atof(value);
						break;

					case CFG_PARAM_Z_RADIUS_CHANGE_TIME:
						entry->m_nZRadiusChangeTime = atoi(value);
						break;

					case CFG_PARAM_Z_RADIUS_CHANGE_AMOUNT:
						entry->m_fZRadiusChangeAmount = atof(value);
						break;

					case CFG_PARAM_ANIMATION_SPEED:
						entry->m_nAnimationSpeed = atoi(value);
						break;

					case CFG_PARAM_START_ANIMATION_FRAME:
						entry->m_nStartAnimationFrame = atoi(value);
						break;

					case CFG_PARAM_FINAL_ANIMATION_FRAME:
						entry->m_nFinalAnimationFrame = atoi(value);
						break;

					case CFG_PARAM_ROTATION_SPEED:
						entry->m_nRotationSpeed = atoi(value);
						break;

					case CFG_PARAM_GRAVITATIONAL_ACCELERATION:
						entry->m_fGravitationalAcceleration = atof(value);
						break;

					case CFG_PARAM_FRICTION_DECCELERATION:
						entry->m_nFrictionDecceleration = atoi(value);
						break;

					case CFG_PARAM_LIFE_SPAN:
						entry->m_nLifeSpan = atoi(value);
						break;

					case CFG_PARAM_POSITION_RANDOM_ERROR:
						entry->m_fPositionRandomError = atof(value);
						break;

					case CFG_PARAM_VELOCITY_RANDOM_ERROR:
						entry->m_fVelocityRandomError = atof(value);
						break;

					case CFG_PARAM_EXPANSION_RATE_ERROR:
						entry->m_fExpansionRateError = atof(value);
						break;

					case CFG_PARAM_ROTATION_RATE_ERROR:
						entry->m_nRotationRateError = atoi(value);
						break;

					case CFG_PARAM_LIFE_SPAN_ERROR_SHAPE:
						entry->m_nLifeSpanErrorShape = atoi(value);
						break;

					case CFG_PARAM_TRAIL_LENGTH_MULTIPLIER:
						entry->m_fTrailLengthMultiplier = atof(value);
						break;
						
					case CFG_PARAM_STRETCH_VALUE_X:
						entry->m_vecTextureStretch.x = atof(value);
						break;

					case CFG_PARAM_STRETCH_VALUE_Y:
						entry->m_vecTextureStretch.y = atof(value);
						break;

					case CFG_PARAM_WIND_FACTOR:
						entry->m_fWindFactor = atof(value);
						break;

					case CFG_PARAM_PARTICLE_CREATE_RANGE:
						entry->m_fCreateRange = SQR(atof(value));
						break;

					case CFG_PARAM_FLAGS:
						entry->Flags = atoi(value);
						break;
				}
				
				value = strtok(nil, delims);

				param++;

				if ( param > CFG_PARAM_LAST )
					param = CFG_PARAM_FIRST;
		
			} while ( value != nil );
		}
	}
}
