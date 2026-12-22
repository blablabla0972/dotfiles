"""Brightness capability with injected discovery and identity-bound I/O."""

from collections import Counter
from concurrent.futures import Future
from dataclasses import dataclass
from threading import Lock
from typing import NamedTuple


class Identity(NamedTuple):
    edid: str
    bus: int | None
    connection: int  # The probe increments this when a connector is rebound.


class Capability(NamedTuple):
    output: str
    backend: str
    identity: Identity
    available: bool = True
    error: str | None = None


class CapabilityError(OSError):
    pass


class StaleRevision(ValueError):
    pass


@dataclass
class _Queue:
    revision: int = -1
    running: bool = False
    pending: tuple[int, Future] | None = None


class DisplayBrightness:
    """The injected I/O must use the supplied binding and fail if it disappears."""

    def __init__(self, probe, read, write):
        self._probe = probe
        self._read = read
        self._write = write
        self._lock = Lock()
        self._queues = {}

    def discover(self):
        return [device._asdict() for device in self._capabilities()]

    def _capabilities(self):
        devices = list(self._probe())
        outputs = Counter(device.output for device in devices)
        buses = Counter(device.identity.bus for device in devices if device.backend == "ddc")
        for device in devices:
            identity = device.identity
            if outputs[device.output] != 1:
                device = device._replace(available=False, error="ambiguous output")
            elif device.backend == "ddc" and (
                not identity.edid or identity.bus is None or buses[identity.bus] != 1
            ):
                device = device._replace(available=False, error="DDC requires an EDID and a unique bus")
            yield device

    def _resolve(self, output, identity):
        matches = [device for device in self._capabilities() if device.output == output]
        if len(matches) != 1 or matches[0].identity != identity:
            raise CapabilityError("display binding changed or is ambiguous")
        device = matches[0]
        if not device.available:
            raise CapabilityError(device.error or "brightness unavailable")
        return device

    def read(self, output, identity):
        value = self._read(self._resolve(output, identity))
        self._resolve(output, identity)
        return value

    def set(self, output, identity, revision, value):
        """Return a future for readback. The first caller drains the device queue."""
        if type(revision) is not int or revision < 0 or type(value) is not int or not 0 <= value <= 100:
            raise ValueError("expected a nonnegative revision and a brightness percent from 0 to 100")
        self._resolve(output, identity)
        future = Future()
        with self._lock:
            queue = self._queues.setdefault((output, identity), _Queue())
            if revision <= queue.revision:
                raise StaleRevision("brightness revision already superseded")
            queue.revision = revision
            previous = queue.pending
            queue.pending = (value, future)
            drain = not queue.running
            queue.running = True
        if previous is not None:
            previous[1].cancel()
        if drain:
            self._drain(output, identity, queue)
        return future

    def _drain(self, output, identity, queue):
        while True:
            with self._lock:
                if queue.pending is None:
                    queue.running = False
                    return
                value, future = queue.pending
                queue.pending = None
            if not future.set_running_or_notify_cancel():
                continue
            try:
                device = self._resolve(output, identity)
                try:
                    self._write(device, value)
                finally:
                    confirmed = self.read(output, identity)
            except Exception as error:
                future.set_exception(error)
            else:
                future.set_result(confirmed)
