// Other looks for the collage pass of grade_pixel_shader.hlsl, picked in the debug panel
// (scripts/collage.lua names them and their three values, in this order). Included after that shader's
// helpers. Every value is a strength with 1 as designed, and every look keeps black paper and iron:
// bone ink, rust and plum, nothing bright.

static const float3 RUST = float3(0.50f, 0.23f, 0.050f);
static const float3 PLUM = float3(0.10f, 0.018f, 0.085f);

float Luma(float3 color)
{
    return dot(color, float3(0.299f, 0.587f, 0.114f));
}

// The frame at another pixel, kept in range
float3 Plate(int2 p)
{
    float3 color = min(max(Source.Load(int3(Clamped(p), 0)).rgb, 0.0f), 64.0f);
    return color / max(1.0f, max(color.r, max(color.g, color.b)));
}

// Tone as the eye sees it, which spreads the dark levels out
float Tone(float3 color)
{
    return sqrt(saturate(Luma(color)));
}

// 1 just outside a character, within reach pixels
float Around(int2 p, float reach)
{
    const float2 ring[8] = { float2(1, 0), float2(-1, 0), float2(0, 1), float2(0, -1), float2(0.7f, 0.7f), float2(-0.7f, 0.7f), float2(0.7f, -0.7f), float2(-0.7f, -0.7f) };
    float here = Distance(p);
    float found = 0.0f;
    [unroll] for (int i = 0; i < 8; i++)
    {
        int2 q = p + int2(round(ring[i] * reach));
        if (IsCharacter(q) && Distance(q) < here + 0.1f)
        {
            found = 1.0f;
        }
    }
    return found;
}

// Gouges in a black block. They lie flat on floors and slant on walls, and widen with the light
// values: spacing, depth of the cut, colour kept
float3 Woodcut(float3 color, float2 position, bool character, float scale, float3 values)
{
    int2 p = int2(position);
    float tone = Tone(color);

    float2 along = float2(0.55f, 0.83f);
    if (Distance(p) < 40.0f)
    {
        float3 normal = ViewNormal(p);
        if (normal.y > 0.65f)
        {
            along = float2(0.05f, 1.0f);
        }
        else if (abs(normal.x) > 0.4f)
        {
            along = normal.x > 0.0f ? float2(0.94f, 0.34f) : float2(0.94f, -0.34f);
        }
    }
    float spacing = max(8.0f * scale * values.x * (character ? 0.6f : 1.0f), 3.0f); // finer on people, to keep faces
    float wobble = (Noise(position / (14.0f * scale)) - 0.5f) * 0.7f + (Noise(position / (3.0f * scale)) - 0.5f) * 0.25f;
    float across = abs(frac(dot(position, along) / spacing + wobble) - 0.5f) * 2.0f;
    float width = saturate((tone * 1.5f - 0.08f) * values.y);
    float soft = 2.0f / spacing;
    float cut = 1.0f - smoothstep(width - soft, width + soft, across);

    float3 hue = color / max(Luma(color), 0.004f);
    float3 ink = lerp(BONE, min(hue * BONE, 2.2f), saturate(0.55f * values.z));
    float3 result = lerp(INK, ink * saturate(tone * 1.05f), cut);
    // the outlines are left standing, pale where the block around them is black
    float line0 = InkLines(p, max(int(scale + 0.5f), 1));
    result = lerp(result, tone > 0.2f ? INK : BONE * 0.22f, line0 * 0.85f);
    if (!character)
    {
        result = lerp(result, BONE * 0.6f, Around(p, 3.0f * scale) * 0.8f);
    }
    return result;
}

// Coarse print on black stock: one round dot to a cell, its size the light there
// values: dot size, ink weight, colour kept
float3 Newsprint(float3 color, float2 position, bool character, float scale, float3 values)
{
    int2 p = int2(position);
    float cell = max(7.0f * scale * values.x, 3.0f);
    if (character)
    {
        cell *= 0.6f; // faces and hands stay readable
    }
    const float2x2 turn = float2x2(0.7071f, 0.7071f, -0.7071f, 0.7071f);
    float2 turned = mul(turn, position);
    float2 centre = (floor(turned / cell) + 0.5f) * cell;
    float3 sampled = Plate(int2(mul(centre, turn))); // v * M turns back
    float tone = Tone(sampled);

    float radius = cell * 0.74f * sqrt(saturate(tone * 1.25f * values.y));
    float dotted = saturate(radius - length(turned - centre) + 0.5f);
    float3 hue = sampled / max(Luma(sampled), 0.004f);
    float3 ink = lerp(BONE, min(hue * BONE, 2.4f), saturate(0.5f * values.z));
    float3 stock = INK + float3(0.012f, 0.009f, 0.007f) * Noise(position / (2.0f * scale));
    float3 result = lerp(stock, ink * saturate(tone * 1.15f), dotted);
    result = lerp(result, INK, InkLines(p, max(int(scale + 0.5f), 1)) * 0.9f);
    // worn type: the ink misses the paper in places
    result *= 1.0f - 0.45f * smoothstep(0.68f, 0.85f, Noise(position / (26.0f * scale))) * Noise(position / (1.5f * scale));
    return result;
}

// The picture torn to scraps and pasted back, each a little out of true
// values: scrap size, torn edge, slip
float3 Scraps(float3 color, float2 position, bool character, float scale, float3 values)
{
    int2 p = int2(position);
    float size = 190.0f * scale * max(values.x, 0.2f);
    // ragged: the tear wanders before the nearest scrap is chosen
    float2 ragged = position
        + (float2(Noise(position / (17.0f * scale)), Noise(position / (17.0f * scale) + 31.0f)) - 0.5f) * 20.0f * scale
        + (float2(Noise(position / (4.0f * scale)), Noise(position / (4.0f * scale) + 71.0f)) - 0.5f) * 7.0f * scale;
    float2 at = ragged / size;
    float2 home = floor(at);

    float nearest = 8.0f;
    float second = 8.0f;
    float2 own = home;
    float2 toOwn = 0.0f;
    float2 toNext = 0.0f;
    for (int y = -1; y <= 1; y++)
    {
        for (int x = -1; x <= 1; x++)
        {
            float2 cellAt = home + float2(x, y);
            float2 point0 = cellAt + float2(Random(cellAt), Random(cellAt + 19.0f));
            float d = distance(at, point0);
            if (d < nearest)
            {
                second = nearest;
                toNext = toOwn;
                nearest = d;
                own = cellAt;
                toOwn = point0 - at;
            }
            else if (d < second)
            {
                second = d;
                toNext = point0 - at;
            }
        }
    }
    float edge = (second - nearest) * size * 0.5f; // pixels from the tear, about

    float2 slip = (float2(Random(own + 5.0f), Random(own + 11.0f)) - 0.5f) * 16.0f * scale * values.z;
    int2 from = p + int2(round(slip * (character ? 0.15f : 1.0f)));
    float3 result = Plate(from);
    float sheet = Random(own + 3.0f);
    result *= lerp(1.0f, 0.45f + 1.3f * sheet, character ? 0.3f : 1.0f);
    result += (sheet > 0.72f ? RUST * 0.07f : sheet < 0.25f ? PLUM * 0.4f : BONE * 0.012f * sheet) * (character ? 0.3f : 1.0f);
    result = lerp(result, INK, InkLines(from, max(int(scale + 0.5f), 1)) * 0.85f);
    result *= 1.0f + (Noise(position / (1.6f * scale)) - 0.5f) * 0.3f;

    // The upper scrap of two shows its pale torn fibre, the lower lies in its shadow
    // some tears run wide and white, others hardly show
    float width = 6.0f * scale * values.y * smoothstep(0.25f, 0.8f, Noise(position / (55.0f * scale))) * (0.5f + Noise(position / (7.0f * scale)));
    float above = step(Random(own + 3.0f), Random(floor((ragged + toNext * size) / size) + 3.0f));
    float fibre = (1.0f - smoothstep(width - 1.0f, width + 1.0f, edge)) * above;
    float shade = (1.0f - smoothstep(0.0f, width * 3.0f + 1.0f, edge)) * (1.0f - above);
    float faint = character ? 0.25f : 1.0f;
    result *= 1.0f - 0.8f * shade * faint * saturate(values.y);
    result = lerp(result, BONE * (0.3f + 0.45f * Tone(result)) * (0.75f + 0.5f * Noise(position / (2.0f * scale))), fibre * faint);
    return result;
}

// Flat cut sheets with heavy black edges; whoever stands there is cut out and lifted off the scene
// values: outline, pale rim, shadow cast
float3 CutOuts(float3 color, float2 position, bool character, float scale, float3 values)
{
    int2 p = int2(position);
    // smoothed first, so that the sheets come out large and clean
    int reach = max(int(3.0f * scale), 1);
    float3 smooth0 = (color + Plate(p + int2(reach, reach)) + Plate(p - int2(reach, reach))
        + Plate(p + int2(reach, -reach)) + Plate(p - int2(reach, -reach))) / 5.0f;
    float tone = Tone(smooth0);
    float step0 = tone * 4.5f;
    float level = (floor(step0) + smoothstep(0.46f, 0.54f, frac(step0))) / 4.5f;
    float3 hue = smooth0 / max(Luma(smooth0), 0.004f);
    float3 result = min(lerp(1.0f.xxx, hue, 1.25f), 2.6f);
    result = max(result, 0.0f) * level * level * 1.15f + PLUM * 0.06f;

    int width = max(int(2.2f * scale * values.x + 0.5f), 1);
    float line0 = values.x > 0.01f ? InkLines(p, width) : 0.0f;
    result = lerp(result, INK, line0);

    if (!character)
    {
        float2 cast = float2(-14.0f, 10.0f) * scale * values.z;
        int2 q = p + int2(round(cast));
        if (values.z > 0.01f && IsCharacter(q) && Distance(q) < Distance(p) + 0.1f)
        {
            result *= 0.12f;
        }
        float rim = (5.0f + 3.0f * Noise(position / (6.0f * scale))) * scale * values.y;
        if (values.y > 0.01f)
        {
            float outer = Around(p, rim + 2.0f * scale);
            result = lerp(result, INK, outer);
            result = lerp(result, BONE * 0.75f, Around(p, rim));
        }
    }
    else if (!IsCharacter(p + int2(width + 1, 0)) || !IsCharacter(p - int2(width + 1, 0))
        || !IsCharacter(p + int2(0, width + 1)) || !IsCharacter(p - int2(0, width + 1)))
    {
        result = lerp(result, INK, saturate(values.x));
    }
    return result;
}

// A worn copy of a copy: charcoal and bone, toner grit and drum streaks. Red alone comes through
// values: contrast, grit, streaks
float3 Photocopy(float3 color, float2 position, bool character, float scale, float3 values)
{
    int2 p = int2(position);
    float tone = Tone(color);
    float grit = Noise(position / (1.3f * scale)) - 0.5f;
    float clump = Noise(position / (7.0f * scale)) - 0.5f;
    float pushed = (tone - 0.22f) * (1.0f + 1.0f * values.x) + 0.30f;
    pushed += (grit * 0.5f + clump * 0.22f) * values.y * (character ? 0.4f : 1.0f);
    float v = saturate(pushed);

    float red = smoothstep(0.45f, 0.75f, (color.r - max(color.g, color.b)) / max(color.r, 0.004f))
        * smoothstep(0.15f, 0.35f, tone);
    float3 result = lerp(BONE * v * sqrt(v), float3(0.75f, 0.04f, 0.06f) * v, red);

    float streak = smoothstep(0.62f, 0.9f, Noise(float2(position.x / (3.0f * scale), position.y / (900.0f * scale))));
    float band = Noise(float2(position.y / (60.0f * scale), 4.0f)) - 0.5f;
    result *= 1.0f - 0.4f * streak * saturate(values.z);
    result += (streak * 0.012f + max(band, 0.0f) * 0.02f) * values.z * BONE;
    // toner flecks on the black
    float fleck = step(0.985f - 0.01f * values.y, Random(floor(position / (2.0f * scale))));
    result += BONE * fleck * 0.09f * saturate(values.y);
    return lerp(result, INK, InkLines(p, max(int(scale * 1.6f + 0.5f), 1)) * 0.9f);
}

// Two iron plates pressed out of register on black: plum for the middle tones, rust for the light
// values: misprint, pitting, rust
float3 RustPrint(float3 color, float2 position, bool character, float scale, float3 values)
{
    int2 p = int2(position);
    int2 slip = int2(round(float2(5.0f, 2.0f) * scale * values.x * (character ? 0.3f : 1.0f)));
    float warm = Tone(Plate(p + slip));
    float cold = Tone(Plate(p - slip));
    float tone = Tone(color);

    float pits = Noise(position / (2.2f * scale)) * 0.6f + Noise(position / (11.0f * scale)) * 0.4f;
    float worn = saturate((pits - 0.5f) * 3.0f * values.y * (character ? 0.4f : 1.0f));

    float3 result = INK;
    result += float3(0.085f, 0.035f, 0.115f) * smoothstep(0.08f, 0.32f, cold) * (1.0f - 0.7f * worn);
    float3 rust = lerp(float3(0.30f, 0.26f, 0.24f), RUST, saturate(values.z)) * max(values.z, 1.0f);
    result += rust * smoothstep(0.24f, 0.56f, warm) * (0.55f + 0.6f * Noise(position / (40.0f * scale))) * (1.0f - worn);
    result += BONE * 0.55f * smoothstep(0.52f, 0.82f, tone) * (1.0f - 0.5f * worn);
    result = lerp(result, INK, InkLines(p, max(int(scale * 1.5f + 0.5f), 1)) * 0.92f);
    if (!character)
    {
        result = lerp(result, BONE * 0.45f, Around(p, 3.0f * scale) * 0.8f);
    }
    return result;
}

float3 CollageVariant(float variant, float3 color, float2 position, bool character, float3 values)
{
    float scale = max(resolution.y / 760.0f, 0.75f);
    float3 result;
    if (variant < 1.5f)
    {
        result = Woodcut(color, position, character, scale, values);
    }
    else if (variant < 2.5f)
    {
        result = Newsprint(color, position, character, scale, values);
    }
    else if (variant < 3.5f)
    {
        result = Scraps(color, position, character, scale, values);
    }
    else if (variant < 4.5f)
    {
        result = CutOuts(color, position, character, scale, values);
    }
    else if (variant < 5.5f)
    {
        result = Photocopy(color, position, character, scale, values);
    }
    else
    {
        result = RustPrint(color, position, character, scale, values);
    }
    // the grade's contrast curve turns colours past 1 inside out
    return saturate(result);
}
