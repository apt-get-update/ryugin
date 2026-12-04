#version 440
// Tints a white icon: its coverage times the colour (premultiplied).
// Compile: make shaders
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec4 tint;
};
layout(binding = 1) uniform sampler2D source;

void main() {
    // tint comes premultiplied: scaling its rgb by its alpha again darkened a faded icon.
    fragColor = tint * texture(source, qt_TexCoord0).a * qt_Opacity;
}
