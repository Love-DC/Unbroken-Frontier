shader_type canvas_item;
uniform sampler2D plants : source_color, filter_linear_mipmap, repeat_disable;
uniform float dim_factor = .34;
uniform float atlas_columns = 12.;
varying vec4 tint;
varying vec2 world;

void vertex() {
	tint = COLOR;
	world = (MODEL_MATRIX * vec4(VERTEX, 0., 1.)).xy;
}

void fragment() {
	// Only the first twelve columns have painted replacements. Keep the
	// generated atlas colors for creator species, including dim memories.
	float column = UV.x * atlas_columns;
	int kind = int(column) % 6;
	// Leave the original corruption marker intact.
	if (column < 12. && kind != 3 && kind != 0) {
		vec2 p = vec2(fract(column), UV.y);
		vec2 tile = floor(world / 16.);
		float variation = fract(dot(mod(tile, 127.), vec2(.413, .719)));
		bool young = kind == 1 || kind == 4;
		bool berry = kind >= 4;
		// Transparent gutters in the painted sheet are slightly off centre.
		vec2 lo = vec2(young ? 0. : .473, berry ? .482 : 0.);
		vec2 hi = vec2(young ? .451 : 1., berry ? 1. : .48);
		float scale = (young ? .84 : .96) * (.91 + .09 * variation);
		vec2 center = vec2(.5 + .06 * (variation - .5), young ? .59 : .47);
		vec2 local = (p - center) / scale + .5;
		if (variation < .5) local.x = 1. - local.x;
		// Bound the mip footprint to prevent adjacent sprites bleeding at 0.5x.
		vec2 uv = mix(lo, hi, local);
		vec2 texel = uv * vec2(textureSize(plants, 0));
		float lod = log2(max(length(dFdx(texel)), length(dFdy(texel))));
		vec4 leaf = textureLod(plants, uv, clamp(lod, 0., 4.));
		float margin = min(min(local.x, local.y), min(1.-local.x, 1.-local.y));
		leaf.a *= smoothstep(0., .035, margin);
		leaf.rgb *= vec3(.91,.94,.90) * (.95 + .09 * variation);
		vec2 d = (p - vec2(.53,.794)) / (scale * vec2(.50,.18));
		float shade = .61 * (1. - smoothstep(.16, 1., dot(d,d))) * (1. - leaf.a);
		float alpha = leaf.a + shade;
		vec3 rgb = (leaf.rgb * leaf.a + vec3(.045,.073,.044) * shade) / max(alpha,.001);
		COLOR = tint * vec4(rgb * (column >= 6. ? dim_factor : 1.), alpha);
	}
}
