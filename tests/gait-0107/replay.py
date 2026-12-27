"""Offline D-line experiment. Inputs are C-line measurements, no app state or IO."""
import math

MODES = ("mac_current", "A_unaligned", "A_aligned", "B", "C", "win_locked")
JITTER = (0, -.002, .001, -.001, 0, .012, 0, 0)
EPS = 1e-10
TURN_PAUSE = .22
LOOPS = 2


def _travel(clip, seconds, speed):
    """Mac gaitTravel in points, with cruise speed in points/second."""
    if clip == "walk":
        return speed * seconds
    if clip == "start":
        u = max(0., 30 * seconds - 14)
        ticks = u * u / 32 if u <= 16 else u - 8
    else:
        u = min(20., max(0., 30 * seconds))
        ticks = u - u * u / 40
    return ticks * speed / 30


def _locked(clip, frame, side, speed, scale):
    """Gait::displacement/advance, native speed and left/right calibration."""
    if clip == "stop":
        return scale * side["stop"][min(frame, 10)]
    initial = 0.
    if clip == "start":
        if frame < 15:
            return _travel("start", frame / 15, speed)
        initial = _travel("start", 1, speed)
        frame -= 15
    halves, i = divmod(frame, 9)
    return initial + halves * speed * .6 + scale * side["stride"][i]


def _corrected(clip, samples, sign, fps, speed, scale):
    """Keep a single shoe planted within each stance. Never fit to check row."""
    points = [_travel(clip, i / fps, speed) for i in range(len(samples) + 1)]
    i = 0
    while i < len(samples):
        stance = samples[i]["stance"]
        if stance is None:
            i += 1
            continue
        end = i + 1
        while end < len(samples) and samples[end]["stance"] == stance:
            end += 1
        for j in range(i, end):
            if samples[j]["foot"] is None or not math.isfinite(samples[j]["foot"]):
                raise ValueError(f"{clip}: invalid stance measurement at {j}")
            delta = sign * scale * (samples[i]["foot"] - samples[j]["foot"])
            # Keep the next stance's nominal start and never move backwards.
            points[j] = min(points[end], max(points[max(i, j-1)], points[i] + delta))
        i = end
    return points


def _clock(rate, jitter):
    yield 0, 0.
    previous = 0.
    tick = 1
    while True:
        offset = 0.
        if jitter is not None:
            offset = jitter(tick) if callable(jitter) else jitter[(tick-1) % len(jitter)]
        time = tick / rate + offset
        if not math.isfinite(time) or time <= previous:
            raise ValueError("jitter produced non-monotonic update times")
        yield tick, time
        previous = time
        tick += 1


def simulate(profile, width, left, hz, power, mode, jitter=None):
    """Return refresh samples, including the first new walk frame after reversal.

    jitter is a repeating sequence of absolute offsets in seconds (first offset
    applies to tick 1), or a function of the positive tick number. The update
    clock and display clock are independent. Coordinates are unrounded points.
    """
    if mode not in MODES or not (width > 0 and hz > 0 and math.isfinite(hz)):
        raise ValueError("invalid mode, panel width or display rate")
    if jitter is not None and not callable(jitter) and not len(jitter):
        raise ValueError("empty jitter sequence")
    fps = profile["fps"]
    clips = profile["clips"]
    scale = width / profile["width"]
    locked = mode == "win_locked"
    speed = profile["speed"] * scale if locked else 50.6 * width / 144
    align = mode in ("A_aligned", "B", "C", "win_locked") or (
        mode == "mac_current" and not power)
    tolerance = min(.003, .1/fps) if align and fps > 0 else 0.
    for name in ("start", "walk", "stop"):
        length = len(clips[name])
        if not length or length != len(clips["right" + name]):
            raise ValueError(f"{name}: incompatible paired clips")
    if fps <= 0 or (locked and (fps != 15 or
            [len(clips[k]) for k in ("start","walk","stop")] != [24,18,18])):
        raise ValueError("incompatible timing for this profile")

    # One common physical timeline for all comparisons. No invented extra
    # update at a phase boundary when a power-saving tick skips over it.
    segments = []
    origin, start = 800., 0.
    for phase, name, facing, cycles in (
            ("start","start",left,1), ("walk","walk",left,LOOPS),
            ("stop","stop",left,1), ("turn","pause",left,1),
            ("turn","start",not left,1), ("turn","walk",not left,0)):
        key = ("" if facing else "right") + ("stop" if name == "pause" else name)
        samples = clips[key]
        sign = -1 if facing else 1
        count = len(samples) * cycles
        duration = TURN_PAUSE if name == "pause" else count / fps
        side = profile["win"]["left" if facing else "right"] if locked else None
        correction = None
        if name == "pause":
            distance = 0.
        elif locked:
            distance = _locked(name, count, side, speed, scale)
        else:
            distance = _travel(name, duration, speed)
            if mode == "C":
                correction = _corrected(name, samples, sign, fps, speed, scale)
        segments.append((start, phase, name, key, facing, sign, origin, side, correction))
        start += duration
        origin += sign * distance

    def states():
        segment = 0
        for tick, updated in _clock(8 if power else 30, jitter):
            while segment+1 < len(segments) and updated+EPS >= segments[segment+1][0]:
                segment += 1
            begin, phase, name, key, facing, sign, x, side, correction = segments[segment]
            elapsed = max(0., updated-begin)
            n = len(clips[key])
            loop = 0
            if name == "pause":
                index = n-1
            elif segment == len(segments)-1:
                index = 0
            else:
                frame = math.floor((elapsed + tolerance) * fps + EPS)
                if name != "walk":
                    frame = min(n-1, frame)
                loop, index = divmod(frame,n)
                if locked:
                    travel = _locked(name, frame, side, speed, scale)
                elif correction is not None:
                    travel = loop * correction[-1] + correction[index]
                else:
                    travel = _travel(name, frame/fps if mode == "B" else elapsed, speed)
                x += sign * travel
            stance = None if name == "pause" else clips[key][index]["stance"]
            yield dict(tick=tick, updated=updated, x=x, left=facing, phase=phase,
                       clip=key, frame=index,
                       stance=None if stance is None else f"{segment}:{loop}:{stance}")
            if segment == len(segments)-1:
                break

    # Present the latest completed logic update at each display refresh.
    stream = states()
    visible = next(stream)
    pending = next(stream, None)
    rows = []
    while True:
        t = len(rows) / hz
        while pending is not None and pending["updated"] <= t + EPS:
            visible = pending
            pending = next(stream, None)
        rows.append(dict(visible,t=t))
        if pending is None:
            return rows
