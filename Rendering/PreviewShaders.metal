#include <metal_stdlib>
using namespace metal;

struct PreviewVertex {
    float4 position [[position]];
    float2 uv;
};

struct PreviewUniforms {
    float2 aspects;
    float4 background;
    float4 backgroundSecondary;
    float4 backgroundGradient;
    float4 camera;
    float4 appearance;
    float4 windowStyle;
    uint4 modes;
    uint4 maskCounts;
    float4 foreground;
    float4 sourceContent;
    float4 focusRect;
    float4 borderColor;
    uint4 safety;
    float4 cursor;
    float4 cursorColor;
    float4 click;
    float4 clickColor;
    float4 cursorOptions;
    float4 clickOptions;
    float4 clickPosition;
    float4 placement;
    float4 colorSpace;
    uint4 alwaysBlur;
    float4 placeholder;
    uint2 cover;
};

float3 pqToLinear(float3 encoded) {
    constexpr float m1 = 0.1593017578125;
    constexpr float m2 = 78.84375;
    constexpr float c1 = 0.8359375;
    constexpr float c2 = 18.8515625;
    constexpr float c3 = 18.6875;
    const float3 p = pow(max(encoded, float3(0.0)), float3(1.0 / m2));
    const float3 numerator = max(p - c1, float3(0.0));
    const float3 denominator = max(c2 - c3 * p, float3(0.000001));
    return pow(numerator / denominator, float3(1.0 / m1));
}

float3 linearToPQ(float3 linear) {
    constexpr float m1 = 0.1593017578125;
    constexpr float m2 = 78.84375;
    constexpr float c1 = 0.8359375;
    constexpr float c2 = 18.8515625;
    constexpr float c3 = 18.6875;
    const float3 p = pow(max(linear, float3(0.0)), float3(m1));
    return pow((c1 + c2 * p) / (1.0 + c3 * p), float3(m2));
}

float3 srgbToLinear(float3 encoded) {
    return select(
        encoded / 12.92,
        pow((encoded + 0.055) / 1.055, float3(2.4)),
        encoded > 0.04045
    );
}

float3 linearToSRGB(float3 linear) {
    return select(
        linear * 12.92,
        1.055 * pow(max(linear, float3(0.0)), float3(1.0 / 2.4)) - 0.055,
        linear > 0.0031308
    );
}

float3 sdrToLinearP3(float3 encoded) {
    const float3 linearSRGB = srgbToLinear(encoded);
    const float3 linearP3 = float3(
        0.82259287 * linearSRGB.r + 0.17753395 * linearSRGB.g,
        0.03319951 * linearSRGB.r + 0.96678350 * linearSRGB.g,
        0.01708535 * linearSRGB.r + 0.07239572 * linearSRGB.g + 0.91030148 * linearSRGB.b
    );
    return linearP3;
}

float4 finishOutput(float4 color, constant PreviewUniforms& uniforms) {
    if (uniforms.colorSpace.x > 0.5) color.rgb = linearToPQ(color.rgb);
    else if (uniforms.colorSpace.y > 0.5) {
        color.rgb = select(
            color.rgb * 12.92,
            1.055 * pow(max(color.rgb, float3(0.0)), float3(1.0 / 2.4)) - 0.055,
            color.rgb > 0.0031308
        );
    }
    return color;
}

float frameCornerCoverage(float2 uv, float radiusY, float outputAspect) {
    if (radiusY <= 0.0) return 1.0;
    float2 radii = float2(radiusY / max(outputAspect, 0.001), radiusY);
    float2 nearest = clamp(uv, radii, 1.0 - radii);
    float edge = length((uv - nearest) * float2(outputAspect, 1.0)) - radiusY;
    float feather = max(fwidth(edge), 0.00001);
    return 1.0 - smoothstep(-feather, feather, edge);
}

float4 finishFrameOutput(float4 color, float2 uv, constant PreviewUniforms& uniforms) {
    float4 result = finishOutput(color, uniforms);
    result.rgb *= frameCornerCoverage(uv, uniforms.windowStyle.z, uniforms.windowStyle.w);
    return result;
}

float4 decodeFrameSample(float4 color, constant PreviewUniforms& uniforms) {
    if (uniforms.colorSpace.x > 0.5) {
        color.rgb = uniforms.colorSpace.z > 0.5 ? sdrToLinearP3(color.rgb) * 0.0203 : pqToLinear(color.rgb);
    }
    else if (uniforms.colorSpace.y > 0.5) color.rgb = sdrToLinearP3(color.rgb);
    return color;
}

float4 sampleFrame(
    texture2d<float> frame,
    sampler frameSampler,
    float2 uv,
    constant PreviewUniforms& uniforms
) {
    const float2 contentUV = clamp(uv, float2(0.0), float2(1.0));
    const float2 frameUV = uniforms.sourceContent.xy + contentUV * uniforms.sourceContent.zw;
    return decodeFrameSample(frame.sample(frameSampler, frameUV), uniforms);
}

struct BlurPassUniforms {
    float4 crop;
    float4 radiusAndSampleStep;
    uint colorMode;
};

fragment float4 blurDownsampleFragment(
    PreviewVertex in [[stage_in]],
    texture2d<float> frame [[texture(0)]],
    constant BlurPassUniforms& uniforms [[buffer(0)]]
) {
    constexpr sampler frameSampler(coord::normalized, address::clamp_to_edge, filter::linear);
    const float2 sourceUV = uniforms.crop.xy + in.uv * uniforms.crop.zw;
    const float2 offset = uniforms.radiusAndSampleStep.zw / 3.0;
    float4 color = float4(0.0);
    for (int y = -1; y <= 1; ++y) {
        const float weightY = y == 0 ? 2.0 : 1.0;
        for (int x = -1; x <= 1; ++x) {
            const float weightX = x == 0 ? 2.0 : 1.0;
            const float4 sampleColor = frame.sample(
                frameSampler,
                clamp(sourceUV + float2(float(x) * offset.x, float(y) * offset.y),
                      uniforms.crop.xy, uniforms.crop.xy + uniforms.crop.zw)
            );
            float3 linearSample = sampleColor.rgb;
            if (uniforms.colorMode == 3) linearSample = sdrToLinearP3(linearSample) * 0.0203;
            else if (uniforms.colorMode == 2) linearSample = pqToLinear(linearSample);
            else if (uniforms.colorMode == 1) linearSample = sdrToLinearP3(linearSample);
            else linearSample = srgbToLinear(linearSample);
            color += float4(linearSample, sampleColor.a) * (weightX * weightY / 16.0);
        }
    }
    return color;
}

float4 separableBlur(
    texture2d<float> frame,
    sampler frameSampler,
    float2 uv,
    float2 axisStep,
    float radius
) {
    // Thirteen adjacent Gaussian samples make a continuous blur at large radii.
    // The old five widely spaced pairs exposed a visible square sampling grid.
    const float step = max(radius / 6.0, 0.5);
    float4 color = frame.sample(frameSampler, uv) * 0.13702;
    color += (frame.sample(frameSampler, uv + axisStep * step)
        + frame.sample(frameSampler, uv - axisStep * step)) * 0.12962;
    color += (frame.sample(frameSampler, uv + axisStep * step * 2.0)
        + frame.sample(frameSampler, uv - axisStep * step * 2.0)) * 0.10972;
    color += (frame.sample(frameSampler, uv + axisStep * step * 3.0)
        + frame.sample(frameSampler, uv - axisStep * step * 3.0)) * 0.08312;
    color += (frame.sample(frameSampler, uv + axisStep * step * 4.0)
        + frame.sample(frameSampler, uv - axisStep * step * 4.0)) * 0.05633;
    color += (frame.sample(frameSampler, uv + axisStep * step * 5.0)
        + frame.sample(frameSampler, uv - axisStep * step * 5.0)) * 0.03417;
    color += (frame.sample(frameSampler, uv + axisStep * step * 6.0)
        + frame.sample(frameSampler, uv - axisStep * step * 6.0)) * 0.01855;
    return color;
}

fragment float4 blurHorizontalFragment(
    PreviewVertex in [[stage_in]],
    texture2d<float> frame [[texture(0)]],
    constant BlurPassUniforms& uniforms [[buffer(0)]]
) {
    constexpr sampler frameSampler(coord::normalized, address::clamp_to_edge, filter::linear);
    const float2 texel = 1.0 / float2(frame.get_width(), frame.get_height());
    return separableBlur(frame, frameSampler, in.uv, float2(texel.x, 0.0), uniforms.radiusAndSampleStep.x);
}

fragment float4 blurVerticalFragment(
    PreviewVertex in [[stage_in]],
    texture2d<float> frame [[texture(0)]],
    constant BlurPassUniforms& uniforms [[buffer(0)]]
) {
    constexpr sampler frameSampler(coord::normalized, address::clamp_to_edge, filter::linear);
    const float2 texel = 1.0 / float2(frame.get_width(), frame.get_height());
    float4 color = separableBlur(frame, frameSampler, in.uv, float2(0.0, texel.y), uniforms.radiusAndSampleStep.y);
    if (uniforms.colorMode == 0) {
        color.rgb = linearToSRGB(color.rgb);
    }
    return color;
}

vertex PreviewVertex previewVertex(uint vertexID [[vertex_id]]) {
    constexpr float2 positions[3] = {
        float2(-1.0, -1.0),
        float2( 3.0, -1.0),
        float2(-1.0,  3.0)
    };
    constexpr float2 coordinates[3] = {
        float2(0.0, 1.0),
        float2(2.0, 1.0),
        float2(0.0, -1.0)
    };
    PreviewVertex out;
    out.position = float4(positions[vertexID], 0.0, 1.0);
    out.uv = coordinates[vertexID];
    return out;
}

float4 sourcePlaceholder(float2 uv, float aspect, float phase, bool hasMedia, texture2d<float> media) {
    constexpr sampler linearSampler(coord::normalized, address::clamp_to_edge, filter::linear);
    float3 background = float3(0.045, 0.049, 0.065);
    if (hasMedia) {
        float mediaAspect = float(media.get_width()) / max(float(media.get_height()), 1.0);
        float2 crop = float2(min(aspect / mediaAspect, 1.0), min(mediaAspect / aspect, 1.0));
        float4 image = media.sample(linearSampler, 0.5 + (uv - 0.5) * crop);
        background = mix(background, clamp(image.rgb / max(image.a, 0.0001), 0.0, 1.0) * 0.76, image.a);
    }
    float2 point = (uv - 0.5) * float2(max(aspect, 1.0), max(1.0 / aspect, 1.0));
    float distance = abs(length(point) - 0.072);
    float feather = max(fwidth(distance), 0.001);
    float ring = 1.0 - smoothstep(0.008 - feather, 0.008 + feather, distance);
    float turn = fract(atan2(point.y, point.x) / 6.2831853 - phase + 1.0);
    float highlight = smoothstep(0.13, 0.92, turn);
    return float4(mix(background, float3(0.91, 0.92, 1.0), ring * (0.18 + 0.82 * highlight)), 1.0);
}

float4 placeholderWorkingColor(float4 color, constant PreviewUniforms& uniforms) {
    if (uniforms.colorSpace.y > 0.5) color.rgb = sdrToLinearP3(color.rgb);
    if (uniforms.colorSpace.x > 0.5) color.rgb *= 0.0203;
    return color;
}

float4 privacyCoverPixel(float2 uv, float aspect, bool hasMedia, texture2d<float> media) {
    if (!hasMedia) return float4(0.0, 0.0, 0.0, 1.0);
    constexpr sampler linearSampler(coord::normalized, address::clamp_to_edge, filter::linear);
    float mediaAspect = float(media.get_width()) / max(float(media.get_height()), 1.0);
    float2 crop = float2(min(aspect / mediaAspect, 1.0), min(mediaAspect / aspect, 1.0));
    float4 image = media.sample(linearSampler, 0.5 + (uv - 0.5) * crop);
    // The uploaded image is premultiplied. Use opaque black behind transparent pixels.
    return float4(image.rgb, 1.0);
}

struct LiveOverlayUniforms {
    float4 rect;       // normalized output rectangle, top-left origin
    float4 crop;       // normalized source crop
    uint shape;
    uint outputMode;  // 0 sRGB, 1 Display P3, 2 HDR PQ
    float cornerRadius;
    float frameCornerRadius;
    float outputAspect;
    float4 placeholder;
};

fragment float4 liveOverlayFragment(
    PreviewVertex in [[stage_in]],
    texture2d<float> overlay [[texture(0)]],
    constant LiveOverlayUniforms& parameters [[buffer(0)]]
) {
    constexpr sampler sampler2d(coord::normalized, address::clamp_to_edge, filter::linear);
    float2 local = (in.uv - parameters.rect.xy) / parameters.rect.zw;
    if (any(local < float2(0.0)) || any(local > float2(1.0))) discard_fragment();
    float2 centered = local * 2.0 - 1.0;
    float coverage = 1.0;
    if (parameters.shape == 1) {
        float radius = clamp(parameters.cornerRadius, 0.0, 0.5);
        float2 q = abs(centered) - (1.0 - radius);
        float edge = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - radius;
        float feather = max(fwidth(edge), 0.001);
        coverage = 1.0 - smoothstep(-feather, feather, edge);
    } else if (parameters.shape == 2) {
        float edge = length(centered) - 1.0;
        float feather = max(fwidth(edge), 0.001);
        coverage = 1.0 - smoothstep(-feather, feather, edge);
    } else if (parameters.shape == 3) {
        float edgeDistance = 2.0;
        bool inside = false;
        for (int cornerIndex = 0; cornerIndex < 10; ++cornerIndex) {
            float angleA = -1.5707963 + float(cornerIndex) * 0.62831853;
            float angleB = angleA + 0.62831853;
            float radiusA = cornerIndex % 2 == 0 ? 1.0 : 0.46;
            float radiusB = cornerIndex % 2 == 0 ? 0.46 : 1.0;
            float2 a = float2(cos(angleA), sin(angleA)) * radiusA;
            float2 b = float2(cos(angleB), sin(angleB)) * radiusB;
            float2 segment = b - a;
            float t = clamp(dot(centered - a, segment) / dot(segment, segment), 0.0, 1.0);
            edgeDistance = min(edgeDistance, length(centered - (a + t * segment)));
            if ((a.y > centered.y) != (b.y > centered.y)
                && centered.x < (b.x - a.x) * (centered.y - a.y) / (b.y - a.y) + a.x) {
                inside = !inside;
            }
        }
        float edge = inside ? -edgeDistance : edgeDistance;
        float feather = max(fwidth(edge), 0.001);
        coverage = 1.0 - smoothstep(-feather, feather, edge);
    }
    float2 uv = parameters.crop.xy + local * parameters.crop.zw;
    float4 color;
    if (parameters.placeholder.x > 1.5) {
        float aspect = parameters.outputAspect * parameters.rect.z / max(parameters.rect.w, 0.0001);
        color = privacyCoverPixel(local, aspect, parameters.placeholder.w > 0.5, overlay);
    } else if (parameters.placeholder.x > 0.5) {
        float aspect = parameters.outputAspect * parameters.rect.z / max(parameters.rect.w, 0.0001);
        color = sourcePlaceholder(local, aspect, parameters.placeholder.y, parameters.placeholder.z > 0.5, overlay);
    } else {
        color = overlay.sample(sampler2d, uv);
    }
    color.rgb /= max(color.a, 0.0001);
    if (parameters.outputMode == 1) {
        color.rgb = linearToSRGB(sdrToLinearP3(color.rgb));
    } else if (parameters.outputMode == 2) {
        color.rgb = linearToPQ(sdrToLinearP3(color.rgb) * 0.0203);
    }
    color.a *= coverage * frameCornerCoverage(in.uv, parameters.frameCornerRadius, parameters.outputAspect);
    return color;
}

float4 unblurredBackgroundPixel(
    float2 outputUV,
    texture2d<float> backgroundImage,
    constant PreviewUniforms& uniforms
) {
    constexpr sampler backgroundSampler(coord::normalized, address::clamp_to_edge, filter::linear);
    float4 solid = uniforms.background;
    if (uniforms.backgroundGradient.w > 0.5) {
        const float2 direction = uniforms.backgroundGradient.xy;
        const float range = max(uniforms.backgroundGradient.z, 0.0001);
        const float phase = max(uniforms.backgroundGradient.w - 1.0, 0.0);
        const float shimmer = phase > 0.0
            ? 0.12 * sin(phase * 0.7 + outputUV.x * 4.0 - outputUV.y * 2.5)
            : 0.0;
        const float position = clamp(dot(outputUV - float2(0.5), direction) / range + 0.5 + shimmer, 0.0, 1.0);
        solid = mix(uniforms.background, uniforms.backgroundSecondary, position);
        if (phase > 0.0) {
            const float ribbon = pow(0.5 + 0.5 * sin(
                phase * 0.43 + outputUV.x * 5.2 + outputUV.y * 3.3
                + 0.4 * sin(phase * 0.27 - outputUV.y * 4.0)
            ), 3.0);
            const float3 lilac = mix(uniforms.background.rgb, uniforms.backgroundSecondary.rgb, 0.78) * 1.18;
            solid.rgb = mix(solid.rgb, lilac, ribbon * 0.22);
        }
    }
    if (uniforms.safety.y == 0) {
        return solid;
    }
    const float imageAspect = float(backgroundImage.get_width()) / max(float(backgroundImage.get_height()), 1.0);
    const float outputAspect = uniforms.aspects.x;
    float2 imageSize = float2(1.0, 1.0);
    if (imageAspect > outputAspect) {
        imageSize.y = outputAspect / imageAspect;
    } else {
        imageSize.x = imageAspect / outputAspect;
    }
    const float2 imageOrigin = (float2(1.0) - imageSize) * 0.5;
    const float2 imageUV = (outputUV - imageOrigin) / imageSize;
    if (any(imageUV < float2(0.0)) || any(imageUV > float2(1.0))) {
        return solid;
    }
    float4 imageColor = backgroundImage.sample(backgroundSampler, imageUV);
    if (uniforms.colorSpace.y > 0.5) {
        imageColor.rgb = sdrToLinearP3(imageColor.rgb);
        if (uniforms.colorSpace.x > 0.5) imageColor.rgb *= 0.0203;
    }
    return float4(mix(solid.rgb, imageColor.rgb, imageColor.a), 1.0);
}

float4 backgroundPixel(
    float2 outputUV,
    texture2d<float> backgroundImage,
    constant PreviewUniforms& uniforms
) {
    const bool blurComposedBackground = uniforms.modes.x == 2 && uniforms.modes.y == 1;
    if (!blurComposedBackground || uniforms.safety.y == 0) {
        return unblurredBackgroundPixel(outputUV, backgroundImage, uniforms);
    }

    const float2 outputPixels = float2(uniforms.camera.w * uniforms.aspects.x, uniforms.camera.w);
    const float2 stepUV = max(uniforms.appearance.x, 0.75) / outputPixels;
    float4 color = unblurredBackgroundPixel(outputUV, backgroundImage, uniforms) * 0.36;
    color += unblurredBackgroundPixel(outputUV + float2(stepUV.x, 0.0), backgroundImage, uniforms) * 0.16;
    color += unblurredBackgroundPixel(outputUV - float2(stepUV.x, 0.0), backgroundImage, uniforms) * 0.16;
    color += unblurredBackgroundPixel(outputUV + float2(0.0, stepUV.y), backgroundImage, uniforms) * 0.16;
    color += unblurredBackgroundPixel(outputUV - float2(0.0, stepUV.y), backgroundImage, uniforms) * 0.16;
    return color;
}

float4 compositeCursor(
    float4 base,
    float2 sourceUV,
    float2 contentSize,
    float4 foreground,
    texture2d<float> cursorImage,
    constant PreviewUniforms& uniforms
) {
    const float2 outputPixels = float2(uniforms.camera.w * uniforms.aspects.x, uniforms.camera.w);
    const bool windowComposition = uniforms.modes.y == 1 && uniforms.maskCounts.y > 0;
    const float zoom = max(uniforms.camera.x, windowComposition ? 0.05 : 0.5);
    const float2 sourcePerOutputPixel = max(
        foreground.zw / (outputPixels * contentSize * zoom),
        float2(0.000001)
    );
    const bool clickActive = uniforms.click.y > 0.5 && uniforms.click.x >= 0.0 && uniforms.click.x < uniforms.click.z
        && (uniforms.click.y != 2.0 || uniforms.clickPosition.z > 0.5)
        && (uniforms.click.y != 3.0 || uniforms.clickPosition.w > 0.5);
    const bool overlayCursor = uniforms.cursorOptions.w > 0.5
        && (uniforms.cursor.w > 0.5 || uniforms.cursorOptions.y > 0.5 || clickActive);
    constexpr sampler cursorSampler(coord::normalized, address::clamp_to_edge, filter::linear);

    if (overlayCursor) {
        const float2 cursorDelta = (sourceUV - uniforms.cursor.xy) / sourcePerOutputPixel;
        const float clickAge = uniforms.click.x;
        const float clickDuration = max(uniforms.click.z, 0.01);
        const float clickProgress = clickActive ? clamp(clickAge / clickDuration, 0.0, 1.0) : 1.0;
        const float clickPulse = clickActive ? 1.0 - clickProgress : 0.0;

        if (uniforms.cursorOptions.y > 0.5) {
            const float highlightRadius = 20.0 + 18.0 * clickPulse;
            const float highlight = (1.0 - smoothstep(highlightRadius * 0.35, highlightRadius, length(cursorDelta))) * 0.17;
            base.rgb = mix(base.rgb, uniforms.cursorColor.rgb, highlight);
        }

        const float baseRadius = 6.2 * uniforms.cursor.z;
        if (uniforms.cursor.w > 0.5) {
            const float radius = baseRadius * (1.0 + uniforms.clickOptions.z * clickPulse * 0.26);
            const float distance = length(cursorDelta);
            const float edge = max(fwidth(distance), 0.75);
            if (uniforms.cursorOptions.x > 0.5) {
                const float shadow = 1.0 - smoothstep(radius + 2.5, radius + 5.0, distance);
                base.rgb = mix(base.rgb, float3(0.0), shadow * 0.42);
            }
            if (uniforms.cursor.w > 1.5 && uniforms.cursorOptions.z > 0.5 && uniforms.cursorOptions.z < 1.5) {
                const float ringDistance = abs(distance - radius);
                const float alpha = 1.0 - smoothstep(1.1, 1.1 + edge, ringDistance);
                base.rgb = mix(base.rgb, uniforms.cursorColor.rgb, alpha * uniforms.cursorColor.a);
            } else if (uniforms.cursor.w > 1.5 && uniforms.cursorOptions.z > 1.5) {
                if (uniforms.cursorOptions.z < 2.5) {
                    const float arm = max(2.0, radius * 0.35);
                    const bool line = (abs(cursorDelta.x) < 1.1 && abs(cursorDelta.y) < radius + arm)
                        || (abs(cursorDelta.y) < 1.1 && abs(cursorDelta.x) < radius + arm);
                    if (line) base.rgb = uniforms.cursorColor.rgb;
                } else if (uniforms.safety.w != 0) {
                    const float iconAspect = float(cursorImage.get_width()) / max(float(cursorImage.get_height()), 1.0);
                    const float2 iconSize = float2(34.0 * uniforms.cursor.z, 34.0 * uniforms.cursor.z / iconAspect);
                    const float2 cursorUV = cursorDelta / iconSize + 0.5;
                    if (all(cursorUV >= float2(0.0)) && all(cursorUV <= float2(1.0))) {
                        const float4 icon = cursorImage.sample(cursorSampler, cursorUV);
                        base.rgb = mix(base.rgb, icon.rgb, icon.a);
                    }
                } else {
                    const float outside = 1.0 - smoothstep(radius - edge, radius + edge, distance);
                    const float inside = 1.0 - smoothstep(radius - 2.0 - edge, radius - 2.0 + edge, distance);
                    base.rgb = mix(base.rgb, float3(0.03, 0.035, 0.045), outside);
                    base.rgb = mix(base.rgb, uniforms.cursorColor.rgb, inside * uniforms.cursorColor.a);
                }
            } else {
                const float outside = 1.0 - smoothstep(radius - edge, radius + edge, distance);
                const float inside = 1.0 - smoothstep(radius - 2.0 - edge, radius - 2.0 + edge, distance);
                base.rgb = mix(base.rgb, float3(0.03, 0.035, 0.045), outside);
                base.rgb = mix(base.rgb, uniforms.cursorColor.rgb, inside * uniforms.cursorColor.a);
            }
        }

        if (clickActive) {
            const float2 clickDelta = (sourceUV - uniforms.clickPosition.xy) / sourcePerOutputPixel;
            const float clickDistance = length(clickDelta);
            const float ringRadius = 8.0 + uniforms.click.w * clickProgress;
            const float ringWidth = max(1.0, 2.5 * (1.0 - clickProgress));
            float4 effectColor = uniforms.clickColor;
            if (uniforms.click.y == 3.0) effectColor = float4(1.0, 0.47, 0.30, uniforms.clickColor.a);
            if (uniforms.clickOptions.x > 0.5) {
                const float alpha = (1.0 - smoothstep(ringWidth, ringWidth + 1.0, abs(clickDistance - ringRadius))) * (1.0 - clickProgress);
                base.rgb = mix(base.rgb, effectColor.rgb, alpha * effectColor.a);
            }
            if (uniforms.click.y == 2.0 && uniforms.clickPosition.z > 0.5) {
                const float doubleRadius = ringRadius + 8.0;
                const float doubleAlpha = (1.0 - smoothstep(ringWidth, ringWidth + 1.0, abs(clickDistance - doubleRadius))) * (1.0 - clickProgress) * 0.78;
                base.rgb = mix(base.rgb, effectColor.rgb, doubleAlpha * effectColor.a);
            }
            if (uniforms.clickOptions.y > 0.5) {
                const float secondProgress = clamp((clickProgress - 0.22) / 0.78, 0.0, 1.0);
                if (clickProgress >= 0.22) {
                    const float secondRadius = 8.0 + uniforms.click.w * secondProgress;
                    const float alpha = (1.0 - smoothstep(ringWidth, ringWidth + 1.0, abs(clickDistance - secondRadius))) * (1.0 - secondProgress) * 0.72;
                    base.rgb = mix(base.rgb, effectColor.rgb, alpha * effectColor.a);
                }
            }
            if (uniforms.clickOptions.w > 0.5) {
                const float highlightRadius = 10.0 + uniforms.click.w * (1.0 - clickProgress) * 0.45;
                const float alpha = (1.0 - smoothstep(0.0, highlightRadius, clickDistance)) * (1.0 - clickProgress) * 0.24;
                base.rgb = mix(base.rgb, effectColor.rgb, alpha * effectColor.a);
            }
        }
    }
    return base;
}

fragment float4 previewFragment(
    PreviewVertex in [[stage_in]],
    texture2d<float> frame [[texture(0)]],
    texture2d<float> blurredFrame [[texture(1)]],
    texture2d<float> backgroundImage [[texture(3)]],
    texture2d<float> cursorImage [[texture(4)]],
    texture2d<float> fallbackImage [[texture(5)]],
    texture2d<float> coverImage [[texture(6)]],
    constant PreviewUniforms& uniforms [[buffer(0)]],
    constant float4* blurMasks [[buffer(1)]],
    constant float4* privacyMasks [[buffer(2)]],
    constant float4* alwaysBlurMasks [[buffer(3)]],
    constant float4* missingDisplays [[buffer(4)]]
) {
    constexpr sampler linearSampler(coord::normalized, address::clamp_to_edge, filter::linear);
    if (uniforms.cover.x == 2) return float4(0.0, 0.0, 0.0, 1.0);
    if (uniforms.safety.z != 0) {
        float3 neutral = uniforms.colorSpace.y > 0.5
            ? sdrToLinearP3(float3(0.075, 0.085, 0.105))
            : float3(0.075, 0.085, 0.105);
        if (uniforms.colorSpace.x > 0.5) neutral *= 0.0203;
        return finishFrameOutput(float4(neutral, 1.0), in.uv, uniforms);
    }
    if (uniforms.cover.x != 0) {
        float4 color = privacyCoverPixel(in.uv, uniforms.aspects.x, uniforms.cover.y != 0, coverImage);
        return finishFrameOutput(placeholderWorkingColor(color, uniforms), in.uv, uniforms);
    }
    if (uniforms.safety.x == 0) {
        return finishFrameOutput(backgroundPixel(in.uv, backgroundImage, uniforms), in.uv, uniforms);
    }
    const bool windowComposition = uniforms.modes.y == 1 && uniforms.maskCounts.y > 0;
    if (uniforms.modes.y == 1 && !windowComposition) {
        return finishFrameOutput(backgroundPixel(in.uv, backgroundImage, uniforms), in.uv, uniforms);
    }
    const float outputAspect = uniforms.aspects.x;
    const float4 foreground = windowComposition ? uniforms.foreground : float4(0.0, 0.0, 1.0, 1.0);
    const float sourceAspect = uniforms.aspects.y * foreground.z / max(foreground.w, 0.0001);
    float2 fitSize = float2(1.0, 1.0);
    if (sourceAspect > outputAspect) {
        fitSize.y = outputAspect / sourceAspect;
    } else {
        fitSize.x = sourceAspect / outputAspect;
    }
    const float2 fillSize = sourceAspect > outputAspect
        ? float2(sourceAspect / outputAspect, 1.0)
        : float2(1.0, outputAspect / sourceAspect);
    float2 contentSize = fitSize;
    if (uniforms.modes.z == 1) {
        contentSize = fillSize;
    } else if (uniforms.modes.z == 2) {
        const float cropFraction = sourceAspect > outputAspect
            ? 1.0 - outputAspect / sourceAspect
            : 1.0 - sourceAspect / outputAspect;
        contentSize = cropFraction <= 0.12 ? fillSize : fitSize;
    } else if (uniforms.modes.z == 3) {
        contentSize = fitSize * clamp(uniforms.placement.x, 0.5, 2.0);
    }
    const float2 anchor = uniforms.modes.z == 3
        ? clamp(uniforms.placement.yz, float2(0.0), float2(1.0))
        : float2(0.5);
    const float2 origin = (float2(1.0) - contentSize) * anchor;

    const float zoom = max(uniforms.camera.x, 0.5);
    const float2 cameraCenter = clamp(uniforms.camera.yz, float2(0.0), float2(1.0));
    const float2 cameraUV = (in.uv - float2(0.5)) / zoom + cameraCenter;
    if (any(cameraUV < float2(0.0)) || any(cameraUV > float2(1.0))) {
        return finishFrameOutput(backgroundPixel(in.uv, backgroundImage, uniforms), in.uv, uniforms);
    }

    const float2 compositionUV = (cameraUV - origin) / contentSize;
    const bool withinSource = all(compositionUV >= float2(0.0)) && all(compositionUV <= float2(1.0));
    if (!withinSource) {
        return finishFrameOutput(backgroundPixel(in.uv, backgroundImage, uniforms), in.uv, uniforms);
    }
    const float2 sourceUV = foreground.xy + compositionUV * foreground.zw;
    const bool sourceMissing = uniforms.placeholder.x > 0.5;
    if (!sourceMissing) {
        for (uint index = 0; index < uint(uniforms.placeholder.w); ++index) {
            float4 display = missingDisplays[index];
            float2 local = (sourceUV - display.xy) / display.zw;
            if (all(local >= 0.0) && all(local <= 1.0)) {
                float displayAspect = sourceAspect * display.z / max(display.w, 0.0001);
                float4 placeholder = sourcePlaceholder(local, displayAspect, uniforms.placeholder.y,
                                                       uniforms.placeholder.z > 0.5, fallbackImage);
                return finishFrameOutput(placeholderWorkingColor(placeholder, uniforms), in.uv, uniforms);
            }
        }
    }

    bool shouldBlur = uniforms.modes.x == 3;
    bool isPrivate = false;
    for (uint index = 0; index < uniforms.maskCounts.x; ++index) {
        const float4 mask = privacyMasks[index];
        isPrivate = isPrivate || (all(sourceUV >= mask.xy) && all(sourceUV <= mask.xy + mask.zw));
    }
    if (uniforms.modes.x == 1) {
        for (uint index = 0; index < uniforms.modes.w; ++index) {
            const float4 mask = blurMasks[index];
            const bool inside = all(sourceUV >= mask.xy) && all(sourceUV <= mask.xy + mask.zw);
            shouldBlur = shouldBlur || inside;
        }
    } else if (uniforms.modes.x == 2) {
        bool insideForeground = false;
        if (uniforms.focusRect.z > 0.0 && uniforms.focusRect.w > 0.0) {
            insideForeground = all(sourceUV >= uniforms.focusRect.xy)
                && all(sourceUV <= uniforms.focusRect.xy + uniforms.focusRect.zw);
        } else {
            for (uint index = 0; index < uniforms.modes.w; ++index) {
                const float4 mask = blurMasks[index];
                insideForeground = insideForeground || (all(sourceUV >= mask.xy) && all(sourceUV <= mask.xy + mask.zw));
            }
        }
        shouldBlur = !insideForeground;
    }
    for (uint index = 0; index < uniforms.alwaysBlur.x; ++index) {
        const float4 mask = alwaysBlurMasks[index];
        shouldBlur = shouldBlur || (all(sourceUV >= mask.xy) && all(sourceUV <= mask.xy + mask.zw));
    }

    float4 sourceColor;
    if (sourceMissing) {
        sourceColor = placeholderWorkingColor(sourcePlaceholder(compositionUV, sourceAspect, uniforms.placeholder.y,
            uniforms.placeholder.z > 0.5, fallbackImage), uniforms);
    } else if (isPrivate) {
        float3 privacyFill = uniforms.colorSpace.y > 0.5
            ? sdrToLinearP3(float3(0.075, 0.085, 0.105))
            : float3(0.075, 0.085, 0.105);
        if (uniforms.colorSpace.x > 0.5) privacyFill *= 0.0203;
        sourceColor = float4(privacyFill, 1.0);
    } else if (!shouldBlur) {
        sourceColor = sampleFrame(frame, linearSampler, sourceUV, uniforms);
    } else {
        constexpr sampler blurSampler(coord::normalized, address::clamp_to_edge, filter::linear);
        sourceColor = blurredFrame.sample(blurSampler, clamp(sourceUV, float2(0.0), float2(1.0)));
    }

    if (uniforms.modes.y == 0) {
        if (sourceMissing) return finishFrameOutput(sourceColor, in.uv, uniforms);
        // The multi-display canvas is transparent between physical displays.
        // Fill those uncovered pixels with the scene background rather than black.
        const float coverage = sampleFrame(frame, linearSampler, sourceUV, uniforms).a;
        if (coverage < 0.999) {
            sourceColor = mix(backgroundPixel(in.uv, backgroundImage, uniforms), sourceColor, coverage);
        }
        if (uniforms.windowStyle.y > 0.5 && uniforms.focusRect.z > 0.0 && uniforms.focusRect.w > 0.0) {
            const bool insideFocus = all(sourceUV >= uniforms.focusRect.xy)
                && all(sourceUV <= uniforms.focusRect.xy + uniforms.focusRect.zw);
            if (insideFocus) {
                const float2 outputPixels = float2(uniforms.camera.w * outputAspect, uniforms.camera.w);
                const float2 sourcePerOutputPixel = foreground.zw / (outputPixels * contentSize * zoom);
                const float2 fromNearEdges = (sourceUV - uniforms.focusRect.xy) / sourcePerOutputPixel;
                const float2 fromFarEdges = (uniforms.focusRect.xy + uniforms.focusRect.zw - sourceUV) / sourcePerOutputPixel;
                const float edgeDistance = min(min(fromNearEdges.x, fromFarEdges.x), min(fromNearEdges.y, fromFarEdges.y));
                const float highlight = (1.0 - smoothstep(1.0, 2.5, edgeDistance)) * uniforms.borderColor.a;
                sourceColor.rgb = mix(sourceColor.rgb, uniforms.borderColor.rgb, highlight);
            }
        }
        return finishFrameOutput(compositeCursor(sourceColor, sourceUV, contentSize, foreground, cursorImage, uniforms), in.uv, uniforms);
    }

    const float2 outputSize = float2(uniforms.camera.w * outputAspect, uniforms.camera.w);
    const float radius = min(uniforms.appearance.y, min(outputSize.x, outputSize.y) * 0.25);
    const float2 point = (cameraUV - origin - contentSize * 0.5) * outputSize * zoom;
    const float2 halfSize = contentSize * outputSize * zoom * 0.5;
    const float2 q = abs(point) - max(halfSize - radius, float2(0.0));
    const float distance = length(max(q, float2(0.0))) + min(max(q.x, q.y), 0.0) - radius;
    const float edge = max(fwidth(distance), 0.8);
    const float alpha = 1.0 - smoothstep(-edge, edge, distance);
    const float foregroundCoverage = alpha * clamp(sourceColor.a, 0.0, 1.0)
        * clamp(uniforms.windowStyle.x, 0.0, 1.0);
    float4 composed = sourceColor;
    if (foregroundCoverage < 0.999) {
        composed = mix(backgroundPixel(in.uv, backgroundImage, uniforms), sourceColor, foregroundCoverage);
    }

    const float shadowRadius = uniforms.appearance.w;
    if (shadowRadius > 0.0) {
        const float shadow = (1.0 - smoothstep(0.0, shadowRadius, distance)) * 0.32;
        composed.rgb = mix(composed.rgb, float3(0.0), shadow * (1.0 - alpha));
    }
    const float borderWidth = uniforms.appearance.z;
    if (borderWidth > 0.0 && distance < 0.0 && distance > -borderWidth) {
        composed = mix(composed, uniforms.borderColor, 0.75);
    }
    return finishFrameOutput(sourceMissing ? composed
        : compositeCursor(composed, sourceUV, contentSize, foreground, cursorImage, uniforms), in.uv, uniforms);
}

fragment float4 presentFragment(
    PreviewVertex in [[stage_in]],
    texture2d<float> frame [[texture(0)]],
    constant float4& aspects [[buffer(0)]]
) {
    constexpr sampler linearSampler(coord::normalized, address::clamp_to_edge, filter::linear);
    float2 contentSize = float2(1.0, 1.0);
    if (aspects.y > aspects.x) {
        contentSize.y = aspects.x / aspects.y;
    } else {
        contentSize.x = aspects.y / aspects.x;
    }
    const float2 origin = (float2(1.0) - contentSize) * 0.5;
    const float2 uv = (in.uv - origin) / contentSize;
    if (any(uv < float2(0.0)) || any(uv > float2(1.0))) {
        return float4(0.035, 0.043, 0.059, 1.0);
    }
    const float4 center = frame.sample(linearSampler, uv);
    if (aspects.z > 0.5) {
        const float2 texel = 1.0 / float2(frame.get_width(), frame.get_height());
        float4 localAverage = center * 0.5;
        localAverage += frame.sample(linearSampler, uv + float2(texel.x, 0.0)) * 0.125;
        localAverage += frame.sample(linearSampler, uv - float2(texel.x, 0.0)) * 0.125;
        localAverage += frame.sample(linearSampler, uv + float2(0.0, texel.y)) * 0.125;
        localAverage += frame.sample(linearSampler, uv - float2(0.0, texel.y)) * 0.125;
        return float4(max(center.rgb + (center.rgb - localAverage.rgb) * 0.4, float3(0.0)), center.a);
    }
    return center;
}

fragment float4 toneMapFragment(
    PreviewVertex in [[stage_in]],
    texture2d<float> frame [[texture(0)]]
) {
    constexpr sampler linearSampler(coord::normalized, address::clamp_to_edge, filter::linear);
    const float3 linearP3 = pqToLinear(frame.sample(linearSampler, in.uv).rgb);
    const float3 linearSRGB = float3(
        1.22474527 * linearP3.r - 0.22490437 * linearP3.g,
        -0.04205797 * linearP3.r + 1.04208100 * linearP3.g,
        -0.01964227 * linearP3.r - 0.07865490 * linearP3.g + 1.09853716 * linearP3.b
    );
    const float3 x = max(linearSRGB, float3(0.0)) * 100.0;
    const float3 mapped = saturate((x * (2.51 * x + 0.03)) / (x * (2.43 * x + 0.59) + 0.14));
    const float3 srgb = select(
        mapped * 12.92,
        1.055 * pow(mapped, float3(1.0 / 2.4)) - 0.055,
        mapped > 0.0031308
    );
    return float4(srgb, 1.0);
}

fragment float4 p3ToSRGBFragment(
    PreviewVertex in [[stage_in]],
    texture2d<float> frame [[texture(0)]]
) {
    constexpr sampler linearSampler(coord::normalized, address::clamp_to_edge, filter::linear);
    const float3 encodedP3 = frame.sample(linearSampler, in.uv).rgb;
    const float3 linearP3 = select(
        encodedP3 / 12.92,
        pow((encodedP3 + 0.055) / 1.055, float3(2.4)),
        encodedP3 > 0.04045
    );
    const float3 linearSRGB = max(float3(
        1.22474527 * linearP3.r - 0.22490437 * linearP3.g,
        -0.04205797 * linearP3.r + 1.04208100 * linearP3.g,
        -0.01964227 * linearP3.r - 0.07865490 * linearP3.g + 1.09853716 * linearP3.b
    ), float3(0.0));
    const float3 srgb = select(
        linearSRGB * 12.92,
        1.055 * pow(linearSRGB, float3(1.0 / 2.4)) - 0.055,
        linearSRGB > 0.0031308
    );
    return float4(srgb, 1.0);
}
