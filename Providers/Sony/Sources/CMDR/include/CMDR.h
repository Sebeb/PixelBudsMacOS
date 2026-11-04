#pragma once
#include <stddef.h>
#include <stdint.h>
#include <mdr-c/Headphones.h>

/// A non-blocking MDRConnection fed by the host's brokered RFCOMM channel. libmdr never
/// sees a Bluetooth object: inbound bytes are pushed in, outbound bytes are drained out.
typedef struct SonyBrokeredConnection SonyBrokeredConnection;

SonyBrokeredConnection *sonyBrokeredConnectionCreate(void);
void sonyBrokeredConnectionDestroy(SonyBrokeredConnection *connection);
/// Stable for the connection's lifetime; pass it to mdrHeadphonesCreate.
MDRConnection *sonyBrokeredConnectionVTable(SonyBrokeredConnection *connection);
/// Returns 0 when the inbound buffer is full and the bytes were not accepted.
int sonyBrokeredConnectionPush(SonyBrokeredConnection *connection, const uint8_t *bytes, size_t count);
/// Copies up to `capacity` queued outbound bytes into `destination`; returns the count.
size_t sonyBrokeredConnectionDrain(SonyBrokeredConnection *connection, uint8_t *destination, size_t capacity);
size_t sonyBrokeredConnectionPendingOutbound(SonyBrokeredConnection *connection);
/// After this, recv and send report MDR_RESULT_ERROR_NO_CONNECTION.
void sonyBrokeredConnectionMarkClosed(SonyBrokeredConnection *connection);

/// The header this target compiled against.
uint32_t sonyMDRHeaderABIVersion(void);

// libmdr's constants are cast macros Swift cannot import. These typed constants are evaluated by
// the C compiler from the pinned header itself, so they cannot drift from it.
static const uint32_t SonyResultOK = MDR_RESULT_OK;
static const uint32_t SonyResultInProgress = MDR_RESULT_INPROGRESS;
static const uint32_t SonyResultNotSupported = MDR_RESULT_ERROR_NOT_SUPPORTED;
static const uint32_t SonyProtocolV1 = MDR_PROTOCOL_V1;
static const uint32_t SonyProtocolV2 = MDR_PROTOCOL_V2;
static const uint32_t SonyPropertyCurrent = MDR_PROPERTY_CURRENT;
static const uint32_t SonyPropertyDesired = MDR_PROPERTY_DESIRED;
static const uint32_t SonyFalse = MDR_FALSE;
static const uint32_t SonyTrue = MDR_TRUE;
static const uint32_t SonyAvailable = MDR_AVAILABILITY_AVAILABLE;
static const uint32_t SonyUnavailable = MDR_AVAILABILITY_UNAVAILABLE;
static const uint32_t SonyInitDefault = MDR_HEADPHONES_INIT_DEFAULT;
static const uint32_t SonySyncDefault = MDR_HEADPHONES_SYNC_DEFAULT;
static const uint32_t SonySyncBattery = MDR_HEADPHONES_SYNC_BATTERY;

static const uint32_t SonyFeatureIdentity = MDR_FEATURE_IDENTITY;
static const uint32_t SonyFeatureBatterySingle = MDR_FEATURE_BATTERY_SINGLE;
static const uint32_t SonyFeatureBatteryLeftRight = MDR_FEATURE_BATTERY_LEFT_RIGHT;
static const uint32_t SonyFeatureBatteryCase = MDR_FEATURE_BATTERY_CASE;
static const uint32_t SonyFeatureNoiseCancelling = MDR_FEATURE_NOISE_CANCELLING;
static const uint32_t SonyFeatureAmbientSound = MDR_FEATURE_AMBIENT_SOUND;
static const uint32_t SonyFeatureAdaptiveAmbient = MDR_FEATURE_ADAPTIVE_AMBIENT_SOUND;
static const uint32_t SonyFeatureSpeakToChat = MDR_FEATURE_SPEAK_TO_CHAT;
static const uint32_t SonyFeatureEqualizer = MDR_FEATURE_EQUALIZER;
static const uint32_t SonyFeatureDSEE = MDR_FEATURE_DSEE;
static const uint32_t SonyFeatureAutoPause = MDR_FEATURE_AUTO_PAUSE;
static const uint32_t SonyFeatureVoiceGuidance = MDR_FEATURE_VOICE_GUIDANCE;
static const uint32_t SonyFeatureWearingStatus = MDR_FEATURE_WEARING_STATUS;
static const uint32_t SonyFeatureMaxValue = MDR_FEATURE_MAX_VALUE;

static const uint32_t SonyEventNone = MDR_EVENT_NONE;
static const uint32_t SonyEventInitializeComplete = MDR_EVENT_INITIALIZE_COMPLETE;
static const uint32_t SonyEventSyncComplete = MDR_EVENT_SYNC_COMPLETE;
static const uint32_t SonyEventApplyComplete = MDR_EVENT_APPLY_COMPLETE;
static const uint32_t SonyEventNeedSync = MDR_EVENT_NEED_SYNC;
static const uint32_t SonyEventUnhandled = MDR_EVENT_UNHANDLED;
static const uint32_t SonyEventInteraction = MDR_EVENT_INTERACTION;
static const uint32_t SonyEventDeviceMessage = MDR_EVENT_DEVICE_MESSAGE;
static const uint32_t SonyEventAlert = MDR_EVENT_ALERT;

static const uint32_t SonyTextModelName = MDR_TEXT_MODEL_NAME;
static const uint32_t SonyTextFirmwareVersion = MDR_TEXT_FIRMWARE_VERSION;
static const uint32_t SonyTextModelSeries = MDR_TEXT_MODEL_SERIES;
static const uint32_t SonyTextLastError = MDR_TEXT_LAST_ERROR;
static const uint32_t SonyTextEqualizerPresetName = MDR_TEXT_EQUALIZER_PRESET_NAME;

static const uint32_t SonyBatteryMain = MDR_BATTERY_MAIN;
static const uint32_t SonyBatteryLeft = MDR_BATTERY_LEFT;
static const uint32_t SonyBatteryRight = MDR_BATTERY_RIGHT;
static const uint32_t SonyBatteryCase = MDR_BATTERY_CASE;
static const uint32_t SonyChargingYes = MDR_CHARGING_YES;
static const uint32_t SonyChargingNo = MDR_CHARGING_NO;
static const uint32_t SonyChargingComplete = MDR_CHARGING_COMPLETE;
static const uint32_t SonyNoiseOff = MDR_NOISE_MODE_OFF;
static const uint32_t SonyNoiseCancelling = MDR_NOISE_MODE_CANCELLING;
static const uint32_t SonyNoiseV1On = MDR_NOISE_MODE_V1_ON;
static const uint32_t SonyNoiseAmbient = MDR_NOISE_MODE_AMBIENT;
static const uint32_t SonyNoiseV1CancellingLevel = MDR_NOISE_AMBIENT_LEVEL_V1_NOISE_CANCELLING;
static const uint32_t SonyEqualizerOff = MDR_EQ_OFF;
static const uint32_t SonyEqualizerUnknown = MDR_EQ_UNKNOWN;
static const uint32_t SonyWearingUnknown = MDR_WEARING_STATUS_UNKNOWN;
static const uint32_t SonyWearingWorn = MDR_WEARING_STATUS_WORN;
static const uint32_t SonyWearingLeftRemoved = MDR_WEARING_STATUS_LEFT_REMOVED;
static const uint32_t SonyWearingRightRemoved = MDR_WEARING_STATUS_RIGHT_REMOVED;
static const uint32_t SonyWearingRemoved = MDR_WEARING_STATUS_REMOVED;
