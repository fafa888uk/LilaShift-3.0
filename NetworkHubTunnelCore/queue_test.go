// SPDX-License-Identifier: GPL-3.0-only
package hubcore

import (
	"context"
	"errors"
	"net"
	"sync/atomic"
	"testing"
	"time"
)

func TestQueueFIFOAndNonBlockingDrain(t *testing.T) {
	ctx := context.Background()
	out := make(chan []byte, 32)
	var drops atomic.Int64
	for i := 0; i < cap(out); i++ {
		if n, err := enqueuePacket(ctx, out, []byte{byte(i)}, &drops, time.Second); err != nil || n != 1 {
			t.Fatalf("write %d: %d, %v", i, n, err)
		}
	}
	for i := 0; i < cap(out); i++ {
		if packet := dequeuePacket(ctx, out, 0); len(packet) != 1 || packet[0] != byte(i) {
			t.Fatalf("read %d: %v", i, packet)
		}
	}
	if dequeuePacket(ctx, out, 0) != nil || drops.Load() != 0 {
		t.Fatal("empty drain or spurious drop")
	}
}

func TestQueueBackpressureAndCancel(t *testing.T) {
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	out := make(chan []byte, 1)
	out <- []byte{7}
	var drops atomic.Int64
	n, err := enqueuePacket(ctx, out, []byte{9}, &drops, time.Millisecond)
	if n != 0 || err == nil || drops.Load() != 1 {
		t.Fatalf("full queue: n=%d err=%v drops=%d", n, err, drops.Load())
	}
	if packet := <-out; packet[0] != 7 {
		t.Fatal("must retain original packet")
	}
	cancel()
	if n, err := enqueuePacket(ctx, out, []byte{1}, &drops, time.Second); n != 0 || !errors.Is(err, net.ErrClosed) || drops.Load() != 1 {
		t.Fatal("shutdown counted as congestion or accepted a packet")
	}
	out <- []byte{4}
	if dequeuePacket(ctx, out, time.Second) != nil {
		t.Fatal("stale bytes escaped a closed session")
	}
}

func TestQueueStopWakesWaiters(t *testing.T) {
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	var drops atomic.Int64
	finished := make(chan bool, 2)
	go func() { finished <- (dequeuePacket(ctx, make(chan []byte), time.Minute) == nil) }()
	go func() {
		_, err := enqueuePacket(ctx, make(chan []byte), []byte{1}, &drops, time.Minute)
		finished <- errors.Is(err, net.ErrClosed)
	}()
	cancel()
	deadline := time.After(time.Second)
	for i := 0; i < 2; i++ {
		select {
		case ok := <-finished:
			if !ok {
				t.Fatal("unexpected packet or error on shutdown")
			}
		case <-deadline:
			t.Fatal("shutdown blocked")
		}
	}
	if drops.Load() != 0 {
		t.Fatal("shutdown counted as congestion")
	}
}

func TestQueueHotPathDoesNotAllocate(t *testing.T) {
	ctx := context.Background()
	out := make(chan []byte, 1)
	var drops atomic.Int64
	packet := []byte{7}
	allocations := testing.AllocsPerRun(1000, func() {
		_, _ = enqueuePacket(ctx, out, packet, &drops, time.Second)
		_ = dequeuePacket(ctx, out, time.Second)
		_ = dequeuePacket(ctx, out, 0)
	})
	if allocations != 0 {
		t.Fatalf("ready queue allocated %v objects", allocations)
	}
}
