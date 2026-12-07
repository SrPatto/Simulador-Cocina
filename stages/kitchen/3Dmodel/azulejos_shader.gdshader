
shader_type spatial;

uniform sampler2D roughness_texture;
uniform sampler2D normal_texture : hint_normal;
uniform sampler2D base_color_texture : source_color;

// Color azul de los azulejos
uniform vec4 tile_color : source_color = vec4(0.05, 0.25, 0.9, 1.0);

// Ajusta estos valores según tu textura
uniform float threshold = 0.85;
uniform float softness = 0.05;

uniform float tile_roughness = 0.15;
uniform float tile_metallic = 0.0;

void fragment() {
	NORMAL_MAP = texture(
    normal_texture,
    UV
).rgb;

NORMAL_MAP_DEPTH = 1.0;
	
	ROUGHNESS = texture(
        roughness_texture, UV
    ).r;
	
    vec3 original = texture(
        base_color_texture, UV
    ).rgb;

    // Detectar las zonas blancas
    float brightness = dot(
        original,
        vec3(0.299, 0.587, 0.114)
    );

    float white_mask = 1.0 - smoothstep(
    threshold - softness,
    threshold + softness,
    brightness
);

    // Azulejos azules, juntas blancas
    ALBEDO = mix(
        tile_color.rgb,
        vec3(1.0),
        white_mask
    );
	ROUGHNESS = tile_roughness;
	METALLIC = tile_metallic;
	SPECULAR = 0.5;
}
