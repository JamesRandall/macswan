import SwanKit
import CGtk
import Foundation

/// Draws the console's picture with OpenGL, letterboxed at its screen's shape: the Mac's Metal, line for line.
@MainActor
final class Renderer {
    private var program: GLuint = 0, vertices: GLuint = 0, texture: GLuint = 0, last: GLuint = 0
    private var size = (width: 0, height: 0), lastSize = (width: 0, height: 0), aspect = 224.0 / 144, follows = false
    private var uniforms: [String: GLint] = [:]
    private var shown: UInt64 = .max, shownAt: UInt64 = .max
    private weak var showing: EmulatorHost?
    /// Whose picture the window last had.
    private(set) weak var drawn: EmulatorHost?
    private(set) var failure: String?

    static func place(shown a: Double, in s: CGSize) -> CGRect {
        var w = s.width, h = s.width / a
        if h > s.height { h = s.height; w = h * a }
        return CGRect(x: (s.width - w) / 2, y: (s.height - h) / 2, width: w, height: h)
    }

    // (All of it's done with the area's context current.)
    func setUp() {
        let header = linux_gl_is_es() != 0 ? "#version 300 es\nprecision highp float;\nprecision highp int;\n" : "#version 150\n"
        guard let v = compile(GLenum(GL_VERTEX_SHADER), header + Self.vertexShader), let f = compile(GLenum(GL_FRAGMENT_SHADER), header + Self.fragmentShader) else { return }
        program = linux_gl_create_program()
        linux_gl_attach_shader(program, v)
        linux_gl_attach_shader(program, f)
        linux_gl_link_program(program)
        linux_gl_delete_shader(v)
        linux_gl_delete_shader(f)
        guard linux_gl_program_ok(program) != 0 else { return fail { linux_gl_program_log(program, $0, $1) } }
        vertices = linux_gl_gen_vertex_array()
        (texture, last) = (linux_gl_gen_texture(), linux_gl_gen_texture())
        for t in [texture, last] { linux_gl_bind_texture(0, t); linux_gl_texture_parameters() }
        (size, lastSize, showing) = ((0, 0), (0, 0), nil)
    }
    func tearDown() {
        if program != 0 { linux_gl_delete_program(program) }
        for t in [texture, last] where t != 0 { linux_gl_delete_texture(t) }
        if vertices != 0 { linux_gl_delete_vertex_array(vertices) }
        (program, texture, last, vertices) = (0, 0, 0, 0)
    }
    private func compile(_ type: GLenum, _ source: String) -> GLuint? {
        let s = linux_gl_create_shader(type)
        linux_gl_shader_source(s, source)
        linux_gl_compile_shader(s)
        guard linux_gl_shader_ok(s) != 0 else { fail { linux_gl_shader_log(s, $0, $1) }; linux_gl_delete_shader(s); return nil }
        return s
    }
    private func fail(_ log: (UnsafeMutablePointer<CChar>, GLsizei) -> Void) {
        var b = [CChar](repeating: 0, count: 4096)
        b.withUnsafeMutableBufferPointer { log($0.baseAddress!, GLsizei($0.count)) }
        failure = String(cString: b)
        NSLog("\(App.name): OpenGL: \(failure!)")
    }

    /// Whether there's something it hasn't drawn.
    var isBehind: Bool {
        let h = Machine.shared.host
        return h !== showing || h.map { let p = $0.published; return p.picture.number != shown || p.now != shownAt } ?? false
    }
    private func set(_ n: String, _ v: Int) { linux_gl_uniform1i(at(n), GLint(v)) }
    private func set(_ n: String, _ v: Double) { linux_gl_uniform1f(at(n), GLfloat(v)) }
    private func at(_ n: String) -> GLint {
        if let l = uniforms[n] { return l }
        let l = linux_gl_uniform_location(program, n)
        uniforms[n] = l
        return l
    }

    func draw(width: Int, height: Int) {
        linux_gl_viewport(0, 0, GLsizei(width), GLsizei(height))
        linux_gl_clear(0, 0, 0)
        let host = Machine.shared.host
        let new = host !== showing
        showing = host
        drawn = host
        guard program != 0, let p = host?.published else { return }
        if new { (size, lastSize) = ((0, 0), (0, 0)) }
        if new || p.picture.number != shown || p.now != shownAt {
            let f = p.picture
            if f.number != shown {
                (texture, last, size, lastSize) = (last, texture, lastSize, size)
                // (One from longer ago would be gone by now.)
                follows = f.number > shown && f.number - shown <= 2
            }
            linux_gl_bind_texture(0, texture)
            (shown, shownAt, aspect) = (f.number, p.now, f.aspect)
            f.pixels.withUnsafeBytes { b in
                if size == (f.width, f.height) { linux_gl_texture_subimage(GLsizei(f.width), GLsizei(f.height), b.baseAddress) } else {
                    linux_gl_texture_image(GLsizei(f.width), GLsizei(f.height), b.baseAddress)
                    size = (f.width, f.height)
                }
            }
        }
        // (Its liquid took a while to turn. Paused, it's had all the time it needs.)
        let s = AppSettings.shared, before = lastSize == size
        let slow = s.displayStyle == .lcd && before && follows && !Machine.shared.paused && !Machine.shared.fullSpeed
        linux_gl_bind_texture(1, before ? last : texture)
        linux_gl_bind_texture(0, texture)
        let r = Self.place(shown: aspect, in: CGSize(width: width, height: height))
        linux_gl_viewport(GLint(r.minX.rounded()), GLint(r.minY.rounded()), GLsizei(r.width.rounded()), GLsizei(r.height.rounded()))
        linux_gl_use_program(program)
        set("t", 0)
        set("before", 1)
        set("style", s.displayStyle == .lcd ? 2 : s.displayStyle == .smooth ? 1 : 0)
        set("pale", !s.paleColours ? 0 : p.colour ? 1 : 2)
        set("perDot", r.width / Double(size.width))
        set("trail", slow ? 0.25 : 0.0)
        linux_gl_bind_vertex_array(vertices)
        linux_gl_draw_quad()
        linux_gl_bind_vertex_array(0)
        linux_gl_use_program(0)
    }

    /// The picture as the window would show it.
    func image(width: Int, height: Int) -> CGImage? {
        guard program != 0 else { return nil }
        ConsoleWindow.area?.makeCurrent()
        let old = linux_gl_framebuffer_binding()
        var target: GLuint = 0
        let f = linux_gl_offscreen(GLsizei(width), GLsizei(height), &target)
        defer { linux_gl_delete_offscreen(f, target, old) }
        draw(width: width, height: height)
        var px = [UInt32](repeating: 0, count: width * height)
        px.withUnsafeMutableBytes { linux_gl_read_pixels(0, 0, GLsizei(width), GLsizei(height), $0.baseAddress) }
        // (From the bottom up.)
        return CGImage(width: width, height: height, pixels: (0..<height).reversed().flatMap { px[$0 * width..<($0 + 1) * width] })
    }

    private static let vertexShader = """
    out vec2 uv;
    void main() {
        vec2 c = vec2((gl_VertexID & 1) == 0 ? -1.0 : 1.0, gl_VertexID < 2 ? -1.0 : 1.0);
        gl_Position = vec4(c, 0.0, 1.0);
        uv = vec2((c.x + 1.0) * 0.5, (1.0 - c.y) * 0.5);
    }
    """

    private static let fragmentShader = """
    in vec2 uv;
    out vec4 result;
    uniform sampler2D t, before;
    uniform int style, pale;
    uniform float perDot, trail;
    #define saturate(x) clamp(x, 0.0, 1.0)

    // Whole pixels, with only their edges blended: no shimmer at odd sizes.
    vec2 crisp(vec2 at, vec2 size) {
        vec2 p = at * size, seam = floor(p + 0.5), w = fwidth(p);
        return (seam + clamp((p - seam) / w, -0.5, 0.5)) / size;
    }
    // What the colour one's screen made of a colour: paler, and never black, with only the light in the room to see it by.
    vec3 inColour(vec3 c) {
        vec3 l = pow(c, vec3(2.0));
        l = vec3(dot(l, vec3(0.78, 0.17, 0.05)), dot(l, vec3(0.09, 0.79, 0.12)), dot(l, vec3(0.07, 0.19, 0.70)));
        return pow(l * 0.84 + vec3(0.040, 0.044, 0.046), vec3(1.0 / 2.0));
    }
    // And the grey one's: dark blue-grey liquid over a pale grey-green sheet.
    vec3 inGrey(vec3 c) { return mix(vec3(0.16, 0.19, 0.22), vec3(0.73, 0.77, 0.70), dot(c, vec3(0.30, 0.59, 0.11))); }

    void main() {
        vec2 size = vec2(textureSize(t, 0));
        vec2 at = style == 1 ? uv : crisp(uv, size);
        vec3 c = mix(texture(t, at).rgb, texture(before, at).rgb, trail);
        if (pale != 0) { c = pale == 2 ? inGrey(c) : inColour(c); }
        // Each dot's a square with a thread round it, once there's room to see one: dark, or on the grey one the sheet behind.
        float strength = style == 2 ? saturate((perDot - 2.0) / 2.0) : 0.0;
        if (strength > 0.0) {
            vec2 p = fract(uv * size), d = min(p, 1.0 - p) * perDot, room = vec2(max(0.75, perDot * 0.085));
            vec2 lit = smoothstep(vec2(0.0), room * 1.6, d);
            float on = lit.x * lit.y;
            c = pale == 2 ? mix(mix(c, inGrey(vec3(1.0)), 0.45 * strength), c, on)
                          : mix(c, pow(saturate(pow(c, vec3(2.2)) * mix(0.50, 1.12, on)), vec3(1.0 / 2.2)), strength);
        }
        result = vec4(c, 1.0);
    }
    """
}
