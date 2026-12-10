class_name HotSurface
extends Area3D
## An area that can burn the player's hands (a burner, a hot pan...).
## Its collision layer must be layer 5 (value 16): hand sensors only look at that layer.

## Temperature (0 = cold, 1 = maximum) from which touching this surface burns.
@export_range(0.0, 1.0) var burn_temperature: float = 0.45

## Kept up to date by whatever owns this surface (a burner or a pan).
var temperature := 0.0


func is_hot() -> bool:
	return temperature >= burn_temperature
