shader_type spatial;
render_mode unshaded, cull_disabled, depth_test_disabled, depth_draw_never, fog_disabled, shadows_disabled;

uniform sampler2D scene_depth : hint_depth_texture, repeat_disable, filter_nearest;
uniform sampler2D fog_cells : repeat_disable, filter_nearest;
uniform vec2 origin_wc3;
uniform vec2 extent_wc3;
uniform float world_scale;

void vertex() {
	POSITION = vec4(VERTEX.xy, 1.0, 1.0);
}

void fragment() {
	float depth = texture(scene_depth, SCREEN_UV).r;
	vec3 ndc = vec3(SCREEN_UV * 2.0 - 1.0, depth);
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	ndc.z = depth * 2.0 - 1.0;
#endif
	vec4 view = INV_PROJECTION_MATRIX * vec4(ndc, 1.0);
	vec3 world = (INV_VIEW_MATRIX * vec4(view.xyz / view.w, 1.0)).xyz;
	vec2 xy = vec2(world.x, -world.z) / world_scale;
	vec2 uv = (xy - origin_wc3) / extent_wc3;
	float state = texture(fog_cells, vec2(uv.x, 1.0 - uv.y)).r;
	ALBEDO = vec3(0.0);
	ALPHA = state < 0.25 ? 1.0 : (state < 0.75 ? 0.55 : 0.0);
}
