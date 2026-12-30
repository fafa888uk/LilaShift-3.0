// SPDX-License-Identifier: GPL-3.0-only
package hubcore

import (
	"context"
	"errors"
	"net"
	"sync/atomic"
	"time"
)

// Keep backpressure bounded. A shutdown is not a congestion drop.
func enqueuePacket(ctx context.Context, out chan<- []byte, data []byte, dropped *atomic.Int64, wait time.Duration) (int, error) {
	if ctx.Err() != nil {
		return 0, net.ErrClosed
	}
	select {
	case out <- data:
		return len(data), nil
	default:
	}
	timer := time.NewTimer(wait)
	defer timer.Stop()
	select {
	case out <- data:
		return len(data), nil
	case <-ctx.Done():
		return 0, net.ErrClosed
	case <-timer.C:
		dropped.Add(1)
		return 0, errors.New("packet flow queue full")
	}
}

// One blocking read per batch; cached and nonblocking reads allocate no timers.
func dequeuePacket(ctx context.Context, out <-chan []byte, wait time.Duration) []byte {
	if ctx.Err() != nil {
		return nil
	}
	select {
	case data := <-out:
		return data
	default:
	}
	if wait <= 0 {
		return nil
	}
	timer := time.NewTimer(wait)
	defer timer.Stop()
	select {
	case <-ctx.Done():
		return nil
	case <-timer.C:
		return nil
	case data := <-out:
		return data
	}
}
