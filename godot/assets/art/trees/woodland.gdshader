shader_type canvas_item;
uniform sampler2D woodland : source_color, filter_linear_mipmap, repeat_disable;
varying vec4 tint;
varying vec2 world;

void vertex() {
	tint = COLOR;
	world = (MODEL_MATRIX * vec4(VERTEX, 0., 1.)).xy;
}

void fragment() {
	// Keep atlas coordinates and visibility entirely under TreeView control.
	float kind = floor(UV.x * 5.);
	vec2 p = vec2(fract(UV.x * 5.), UV.y);
	vec2 tile = mod(floor(world / 16.), 127.);
	float seed = fract(dot(tile, vec2(.413,.719)) + .017 * tile.x * tile.y);
	bool stump = kind == 2.;
	float cell = stump ? 3. : floor(seed * 3.);
	vec2 quadrant = vec2(mod(cell, 2.), floor(cell * .5));
	float mature_scale = .89 + .11 * fract(seed * 13.);
	float stage_scale = kind == 3. ? .36 : (kind == 4. ? .65 : 1.);
	float scale = stump ? .56 : mature_scale * stage_scale;
	vec2 local = (p - vec2(.5,.96)) / scale + vec2(.5,.96);
	// Derivatives of continuous world coordinates stay valid at tile seams.
	float lod = log2(float(textureSize(woodland, 0).x) * .5 / scale *
		max(length(dFdx(world)), length(dFdy(world))) / 16.);
	vec4 leaf = textureLod(woodland, (quadrant + clamp(local, 0., 1.)) * .5, clamp(lod, 0., 4.));
	float margin = min(min(local.x, local.y), min(1.-local.x, 1.-local.y));
	leaf.a *= smoothstep(0., .032, margin);
	vec2 shadow_center = vec2(.5,.96) + (vec2(.52,.855) - vec2(.5,.96)) * stage_scale;
	vec2 d = (p - shadow_center) / (vec2(stump ? .33 : .47,.14) * stage_scale);
	float shade = .69 * (1. - smoothstep(.10, 1., dot(d,d))) * (1. - leaf.a);
	float alpha = leaf.a + shade;
	vec3 rgb = (leaf.rgb * leaf.a + vec3(.045,.073,.044) * shade) / max(alpha,.001);
	COLOR = tint * vec4(rgb, alpha);
}
