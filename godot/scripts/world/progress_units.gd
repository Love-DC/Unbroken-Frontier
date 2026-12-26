extends RefCounted
## Format boundary for converting work progress between seconds and integer ppm.

const PPM_SCALE: int = 1_000_000
const FULL_PPM: int = PPM_SCALE
const NOT_FULL_MAX_PPM: int = FULL_PPM - 1
const PROGRESS_EPSILON: float = 0.000001


static func encode_ppm(progress_seconds: float, required_seconds: float, finished: bool) -> int:
	if finished:
		return FULL_PPM
	if required_seconds <= 0.0:
		return 0
	return clampi(floori(progress_seconds / required_seconds * PPM_SCALE + 0.000001),
		0, NOT_FULL_MAX_PPM)


static func seconds_from_ppm(ppm: int, required_seconds: float) -> float:
	if ppm == FULL_PPM:
		return required_seconds
	if required_seconds <= 0.0 or ppm <= 0:
		return 0.0
	return minf(float(ppm) / PPM_SCALE * required_seconds,
		maxf(0.0, required_seconds - 2.0 * PROGRESS_EPSILON))


static func legacy_ppm_from_seconds(progress_seconds: float, required_seconds: float, finished: bool, cap: int = NOT_FULL_MAX_PPM) -> int:
	if finished:
		return FULL_PPM
	if required_seconds <= 0.0:
		return 0
	return clampi(floori(progress_seconds / required_seconds * PPM_SCALE), 0, cap)


static func is_valid_ppm(value: Variant) -> bool:
	if typeof(value) == TYPE_INT:
		return value >= 0 and value <= FULL_PPM
	if typeof(value) == TYPE_FLOAT:
		return is_finite(value) and value >= 0.0 and value <= FULL_PPM and value == floorf(value)
	return false
