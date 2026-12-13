shader_type canvas_item;

uniform sampler2D ore : source_color, filter_linear_mipmap, repeat_disable;
uniform float dim_factor = .34;
varying vec4 tint;

void vertex() {
	tint = COLOR;
}

// Keep each sprite inside its own quadrant even under minification.
vec4 rock(vec2 local, vec2 slot) {
	vec2 texel = local * .5 * vec2(textureSize(ore, 0));
	float lod = log2(max(length(dFdx(texel)), length(dFdy(texel))));
	vec4 c = textureLod(ore, (slot + local) * .5, clamp(lod, 0., 3.));
	vec2 margin = min(local, 1. - local);
	c.a *= smoothstep(0., .035, min(margin.x, margin.y));
	return c;
}

void fragment() {
	vec2 cell = UV * vec2(14., 2.);
	vec2 p = fract(cell);
	int kind = int(cell.x) % 7;
	bool both = kind >= 5;
	float copper = float(1 - kind % 2);
	vec4 vein = vec4(0.);
	vec4 pile = vec4(0.);
	if (kind <= 2 || both) {
		vec2 local = both ? p / .79 : p;
		vein = rock(local, vec2(copper, 0.));
	}
	if (kind >= 3) {
		vec2 local = both ? (p - vec2(.44,.47)) / .57 : (p - vec2(.085,.21)) / .83;
		pile = rock(local, vec2(cell.y >= 1. ? 1.-copper : copper, 1.));
	}
	float under = vein.a * (1. - pile.a);
	vec2 d = (p - vec2(.51,.84)) / vec2(.49,.14);
	float shade = .55 * (1. - smoothstep(.1,1.,dot(d,d))) * (1. - pile.a - under);
	float alpha = pile.a + under + shade;
	vec3 rgb = (pile.rgb * pile.a + vein.rgb * under + vec3(.06,.04,.03) * shade) / max(alpha, .001);
	COLOR = tint * vec4(rgb * (cell.x >= 7. ? dim_factor : 1.), alpha);
}
