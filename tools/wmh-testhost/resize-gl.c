/* Resizes its OpenGL window twice, binding framebuffer 0 and clearing it
 * after each resize, without a SwapBuffers in between, as MonoGame does at
 * start-up. In host mode the driver moved one texture to each new surface,
 * and macOS then did the larger size's pending clear on the smaller
 * surface: Metal's assertion failed ("IOSurface texture: bytesPerRow (5120)
 * must be greater or equal to (7680) bytes"), and the game hung. Run it
 * under wmh-testhost (AGENTS.md) with EmulateModeset off, and look for
 * "failed assertion" in the log. It prints "done" either way.
 *
 * Build: x86_64-w64-mingw32-clang -O1 -o resize-gl.exe resize-gl.c -luser32
 *   -lgdi32 -lopengl32
 */
#include <windows.h>
#include <stdio.h>
#include <GL/gl.h>

static void (WINAPI *pglBindFramebuffer)(GLenum, GLuint);

static void clear(HWND window, float green)
{
    RECT r;

    GetClientRect(window, &r);
    pglBindFramebuffer(0x8d40 /* GL_FRAMEBUFFER */, 0);
    glViewport(0, 0, r.right, r.bottom);
    glClearColor(0.0f, green, 0.0f, 1.0f);
    glClear(GL_COLOR_BUFFER_BIT | GL_DEPTH_BUFFER_BIT);
}

int main(void)
{
    static const int sizes[][2] = { { 800, 480 }, { 1920, 1080 }, { 1280, 720 } };
    PIXELFORMATDESCRIPTOR pfd = { sizeof(pfd), 1, PFD_DRAW_TO_WINDOW | PFD_SUPPORT_OPENGL | PFD_DOUBLEBUFFER,
                                  PFD_TYPE_RGBA, 32 };
    WNDCLASSA wc = { 0 };
    HWND window;
    HGLRC rc;
    HDC hdc;
    MSG msg;
    int i;

    pfd.cDepthBits = 24;
    wc.lpfnWndProc = DefWindowProcA;
    wc.hInstance = GetModuleHandleA(NULL);
    wc.lpszClassName = "resize-gl";
    RegisterClassA(&wc);
    window = CreateWindowA("resize-gl", "resize-gl", WS_POPUP | WS_VISIBLE, 0, 0, sizes[0][0], sizes[0][1],
                           NULL, NULL, wc.hInstance, NULL);
    hdc = GetDC(window);
    SetPixelFormat(hdc, ChoosePixelFormat(hdc, &pfd), &pfd);
    rc = wglCreateContext(hdc);
    wglMakeCurrent(hdc, rc);
    pglBindFramebuffer = (void *)wglGetProcAddress("glBindFramebuffer");

    for (i = 0; i < 3; i++)
    {
        SetWindowPos(window, NULL, 0, 0, sizes[i][0], sizes[i][1], SWP_NOMOVE | SWP_NOZORDER);
        printf("clearing at %dx%d\n", sizes[i][0], sizes[i][1]); fflush(stdout);
        clear(window, 0.3f * i);
    }
    for (i = 0; i < 30; i++)
    {
        while (PeekMessageA(&msg, NULL, 0, 0, PM_REMOVE)) DispatchMessageA(&msg);
        clear(window, 1.0f);
        SwapBuffers(hdc);
        Sleep(20);
    }
    printf("done, error %#x\n", glGetError()); fflush(stdout);
    return 0;
}
