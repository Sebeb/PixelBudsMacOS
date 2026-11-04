#include "CMDR.h"
#include <pthread.h>
#include <stdlib.h>
#include <string.h>

// A libmdr ABI break must be a deliberate extension release, never a silent relink.
_Static_assert(MDR_ABI_VERSION == 9u, "libmdr C ABI changed; review the bridge before bumping");

#define SONY_INBOUND_CAPACITY (64 * 1024)
#define SONY_OUTBOUND_CAPACITY (64 * 1024)

struct SonyBrokeredConnection {
    MDRConnection vtable;
    pthread_mutex_t lock;
    uint8_t inbound[SONY_INBOUND_CAPACITY];
    size_t inboundStart, inboundCount;
    uint8_t outbound[SONY_OUTBOUND_CAPACITY];
    size_t outboundCount;
    int closed;
};

// The host already owns the open channel; libmdr's connect is a formality here.
static MDRResult brokeredConnect(void *user, const char *address, const char *service) {
    (void)user; (void)address; (void)service;
    return MDR_RESULT_OK;
}

static void brokeredDisconnect(void *user) {
    sonyBrokeredConnectionMarkClosed(user);
}

static MDRResult brokeredRecv(void *user, char *destination, int size, int *received) {
    SonyBrokeredConnection *c = user;
    *received = 0;
    pthread_mutex_lock(&c->lock);
    if (c->inboundCount == 0) {
        int closed = c->closed;
        pthread_mutex_unlock(&c->lock);
        return closed ? MDR_RESULT_ERROR_NO_CONNECTION : MDR_RESULT_INPROGRESS;
    }
    size_t count = c->inboundCount < (size_t)size ? c->inboundCount : (size_t)size;
    for (size_t i = 0; i < count; i++) {
        destination[i] = (char)c->inbound[(c->inboundStart + i) % SONY_INBOUND_CAPACITY];
    }
    c->inboundStart = (c->inboundStart + count) % SONY_INBOUND_CAPACITY;
    c->inboundCount -= count;
    pthread_mutex_unlock(&c->lock);
    *received = (int)count;
    return MDR_RESULT_OK;
}

static MDRResult brokeredSend(void *user, const char *source, int size, int *sent) {
    SonyBrokeredConnection *c = user;
    *sent = 0;
    pthread_mutex_lock(&c->lock);
    if (c->closed) {
        pthread_mutex_unlock(&c->lock);
        return MDR_RESULT_ERROR_NO_CONNECTION;
    }
    size_t space = SONY_OUTBOUND_CAPACITY - c->outboundCount;
    size_t count = (size_t)size < space ? (size_t)size : space;
    memcpy(c->outbound + c->outboundCount, source, count);
    c->outboundCount += count;
    pthread_mutex_unlock(&c->lock);
    *sent = (int)count;
    // A partial send is reported as in progress so libmdr retries the remainder.
    return count == (size_t)size ? MDR_RESULT_OK : MDR_RESULT_INPROGRESS;
}

static MDRResult brokeredPoll(void *user, int timeout) {
    (void)timeout;
    SonyBrokeredConnection *c = user;
    pthread_mutex_lock(&c->lock);
    int closed = c->closed;
    pthread_mutex_unlock(&c->lock);
    return closed ? MDR_RESULT_ERROR_NO_CONNECTION : MDR_RESULT_OK;
}

static MDRResult brokeredDevices(void *user, MDRDeviceInfo **list, int *count) {
    (void)user;
    *list = NULL;
    *count = 0;
    return MDR_RESULT_OK;
}

static MDRResult brokeredFreeDevices(void *user, MDRDeviceInfo **list) {
    (void)user;
    *list = NULL;
    return MDR_RESULT_OK;
}

static const char *brokeredLastError(void *user) {
    SonyBrokeredConnection *c = user;
    return c->closed ? "brokered channel closed" : "brokered channel";
}

SonyBrokeredConnection *sonyBrokeredConnectionCreate(void) {
    SonyBrokeredConnection *c = calloc(1, sizeof(*c));
    if (!c) return NULL;
    pthread_mutex_init(&c->lock, NULL);
    c->vtable = (MDRConnection){c, brokeredConnect, brokeredDisconnect, brokeredRecv, brokeredSend,
                                brokeredPoll, brokeredDevices, brokeredFreeDevices, brokeredLastError};
    return c;
}

void sonyBrokeredConnectionDestroy(SonyBrokeredConnection *c) {
    if (!c) return;
    pthread_mutex_destroy(&c->lock);
    free(c);
}

MDRConnection *sonyBrokeredConnectionVTable(SonyBrokeredConnection *c) { return &c->vtable; }

int sonyBrokeredConnectionPush(SonyBrokeredConnection *c, const uint8_t *bytes, size_t count) {
    pthread_mutex_lock(&c->lock);
    if (c->closed || count > SONY_INBOUND_CAPACITY - c->inboundCount) {
        pthread_mutex_unlock(&c->lock);
        return 0;
    }
    for (size_t i = 0; i < count; i++) {
        c->inbound[(c->inboundStart + c->inboundCount + i) % SONY_INBOUND_CAPACITY] = bytes[i];
    }
    c->inboundCount += count;
    pthread_mutex_unlock(&c->lock);
    return 1;
}

size_t sonyBrokeredConnectionDrain(SonyBrokeredConnection *c, uint8_t *destination, size_t capacity) {
    pthread_mutex_lock(&c->lock);
    size_t count = c->outboundCount < capacity ? c->outboundCount : capacity;
    memcpy(destination, c->outbound, count);
    memmove(c->outbound, c->outbound + count, c->outboundCount - count);
    c->outboundCount -= count;
    pthread_mutex_unlock(&c->lock);
    return count;
}

size_t sonyBrokeredConnectionPendingOutbound(SonyBrokeredConnection *c) {
    pthread_mutex_lock(&c->lock);
    size_t count = c->outboundCount;
    pthread_mutex_unlock(&c->lock);
    return count;
}

void sonyBrokeredConnectionMarkClosed(SonyBrokeredConnection *c) {
    pthread_mutex_lock(&c->lock);
    c->closed = 1;
    pthread_mutex_unlock(&c->lock);
}

uint32_t sonyMDRHeaderABIVersion(void) { return MDR_ABI_VERSION; }
