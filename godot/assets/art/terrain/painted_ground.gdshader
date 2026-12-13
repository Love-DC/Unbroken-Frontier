shader_type canvas_item;
render_mode unshaded;

uniform sampler2D paint : source_color, filter_linear_mipmap, repeat_disable;
uniform vec2 origin;

float hash2(vec2 p) {
	vec3 q = fract(vec3(p.xyx) * vec3(.1031,.1030,.0973));
	q += dot(q, q.yzx + 33.33);
	return fract((q.x + q.y) * q.z);
}

float grain(vec2 p) {
	vec2 i = floor(p);
	vec2 f = smoothstep(vec2(0.), vec2(1.), fract(p));
	return mix(mix(hash2(i), hash2(i + vec2(1,0)), f.x),
		mix(hash2(i + vec2(0,1)), hash2(i + vec2(1,1)), f.x), f.y);
}

// The mask contains only the public atlas rows. Zero means hidden or absent.
int row_at(sampler2D mask, vec2 p) {
	return int(round(texture(mask, (p + 1.5) / 34.).r * 255.));
}

vec3 surface(int id, vec2 uv, vec2 dx, vec2 dy) {
	// The rock and snow trial uses the sandy brushwork as a value map.
	int slot = id >= 4 ? 1 : id;
	vec2 offset = vec2(float(slot % 2), float(slot / 2));
	vec3 c = textureGrad(paint, .5 * (offset + uv), dx, dy).rgb;
	if (id == 4) return vec3(.53,.53,.55) * (c.g + .36);
	if (id == 5) return vec3(.82,.89,.94) * (c.g * .55 + .69);
	if (id == 3) return c * vec3(.78,1.14,1.25);
	if (id == 2) return c * vec3(.91,1.06,1.13);
	return c;
}

void fragment() {
	vec2 p = UV * 34. - 1.;
	int center = row_at(TEXTURE, floor(p));
	if (center == 0) {
		COLOR = vec4(0.);
	} else {
		vec2 world = origin + p;
		float broad = grain(world * .46);
		float detail = grain(world * 4.2);
		float fleck = grain(world * 13.);
		float wave = (detail-.5)*.27 + (fleck-.5)*.12;
		vec2 q = p - .5 + vec2(wave, wave * .67) + .19 * (vec2(broad,grain(world.yx*.83))-.5);
		vec2 base = floor(q);
		vec2 f = smoothstep(vec2(.16),vec2(.84),fract(q));
		vec4 weights = vec4(1.-f.x, f.x, 1.-f.x, f.x) * vec4(1.-f.y,1.-f.y,f.y,f.y);
		// Skew the mirror axes away from the grid and from each other.
		vec2 brush = world + vec2(.32, -.23) * world.yx + vec2(5., 8.);
		vec2 uv = (brush + vec2(broad,grain(world*.31)) * .94) / 13.;
		uv = .04 + .92 * abs(fract(uv*.5)*2.-1.);
		// Derive mip level before the discontinuous atlas slot offset.
		vec2 dx = dFdx(uv) * .5;
		vec2 dy = dFdy(uv) * .5;
		int primary = (center-1) % 7;
		vec3 ground = surface(primary, uv, dx, dy);
		vec3 albedo = vec3(0.);
		float water = 0.;
		for (int i=0; i<4; i++) {
			int r = row_at(TEXTURE, base + vec2(float(i%2), float(i/2)));
			if (r == 0) r = center;
			int id = (r-1) % 7;
			if (weights[i] > 0.) {
				albedo += weights[i] * (id == primary ? ground : surface(id,uv,dx,dy));
			}
			if (id == 0) water += weights[i];
		}
		// A narrow broken line of foam only where known water meets land.
		float edge = 1.-smoothstep(.015,.13,abs(water-.59));
		albedo = mix(albedo,vec3(.84,.94,.84),edge * (.3+.6*detail));
		albedo *= .92 + .16*broad;
		if (center >= 8) albedo *= vec3(.48,.51,.57);
		COLOR = vec4(albedo,1.);
	}
}
