shader_type canvas_item;
render_mode unshaded;

uniform vec2 sun = vec2(.2, 1.);
uniform vec3 ambient = vec3(1.);
varying vec2 local;
varying vec4 tint;

void vertex() {
	// The painted worker is centred, with a 4 x 2 atlas and no sprite offset.
	local = VERTEX * TEXTURE_PIXEL_SIZE * vec2(4., 2.) + .5;
	tint = COLOR;
}

void fragment() {
	// Project this exact pose onto the ground from its boot line. Keep the
	// projected stencil inside the current frame, including during flips.
	vec2 foot = local - vec2(.5, .90);
	float height = (.91 - local.y) / .22;
	vec2 pose = vec2(local.x - sun.x * height, .90 - height);
	vec2 direction = vec2(sign(dFdx(UV.x)), 1.);
	vec2 cast_uv = UV + (clamp(pose, .03, .97) - local) * direction / vec2(4., 2.);
	float silhouette = textureGrad(TEXTURE, cast_uv, dFdx(UV)*1.6, dFdy(UV)*1.6).a;
	vec2 d = foot / vec2(.38, .095);
	float contact = (1. - smoothstep(.05, 1., dot(d,d))) * .70;
	float cast = silhouette * smoothstep(.0, .1, height) * (1. - smoothstep(.70, .9, height));
	cast *= (1. - smoothstep(.37, .49, abs(foot.x))) * .42 * sun.y;
	vec4 body = texture(TEXTURE, UV) * tint;
	body.rgb *= mix(vec3(1.), ambient, .48);
	float shade = (contact + cast * (1. - contact)) * (1. - body.a) * tint.a;
	float alpha = body.a + shade;
	COLOR = vec4((body.rgb * body.a + vec3(.04,.045,.07) * shade) / max(alpha,.001), alpha);
}
