<#
  Confere se o Windows oferece OpenGL 3.3, que o jogo precisa para abrir.
  Checks whether Windows provides OpenGL 3.3, which the game needs to start.

  Faz o mesmo que o SDL faz no jogo: cria uma janela escondida, um contexto OpenGL comum
  e, com wglCreateContextAttribsARB, um contexto 3.3 core. Sem driver de vídeo, numa
  máquina virtual sem 3D ou pela Área de Trabalho Remota, o Windows só tem o OpenGL 1.1
  genérico da Microsoft e o jogo fecha logo ao abrir.

  Escreve uma linha e sai com:
    0  OK|<versão>|<placa>      tem OpenGL 3.3
    1  FALTA|<versão>|<placa>   não tem
    2  ERRO|<mensagem>          o teste não rodou (não dá para saber: não avisar)

  Roda num processo separado (installer-windows.ps1 e setup.ps1 chamam
  powershell -File opengl-check.ps1): um driver com defeito não derruba quem chamou.
#>
$ErrorActionPreference = 'Stop'
try {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

public static class IssOpenGl {
    [StructLayout(LayoutKind.Sequential)]
    struct PIXELFORMATDESCRIPTOR {
        public ushort nSize, nVersion;
        public uint dwFlags;
        public byte iPixelType, cColorBits, cRedBits, cRedShift, cGreenBits, cGreenShift,
                    cBlueBits, cBlueShift, cAlphaBits, cAlphaShift, cAccumBits, cAccumRedBits,
                    cAccumGreenBits, cAccumBlueBits, cAccumAlphaBits, cDepthBits, cStencilBits,
                    cAuxBuffers, iLayerType, bReserved;
        public uint dwLayerMask, dwVisibleMask, dwDamageMask;
    }

    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern IntPtr CreateWindowExW(uint exStyle, string cls, string name, uint style,
        int x, int y, int w, int h, IntPtr parent, IntPtr menu, IntPtr inst, IntPtr param);
    [DllImport("user32.dll")] static extern bool DestroyWindow(IntPtr hwnd);
    [DllImport("user32.dll")] static extern IntPtr GetDC(IntPtr hwnd);
    [DllImport("user32.dll")] static extern int ReleaseDC(IntPtr hwnd, IntPtr hdc);
    [DllImport("gdi32.dll")] static extern int ChoosePixelFormat(IntPtr hdc, ref PIXELFORMATDESCRIPTOR pfd);
    [DllImport("gdi32.dll")] static extern bool SetPixelFormat(IntPtr hdc, int fmt, ref PIXELFORMATDESCRIPTOR pfd);
    [DllImport("opengl32.dll")] static extern IntPtr wglCreateContext(IntPtr hdc);
    [DllImport("opengl32.dll")] static extern bool wglMakeCurrent(IntPtr hdc, IntPtr ctx);
    [DllImport("opengl32.dll")] static extern bool wglDeleteContext(IntPtr ctx);
    [DllImport("opengl32.dll")] static extern IntPtr wglGetProcAddress(string name);
    [DllImport("opengl32.dll")] static extern IntPtr glGetString(uint name);

    [UnmanagedFunctionPointer(CallingConvention.StdCall)]
    delegate IntPtr CreateContextAttribs(IntPtr hdc, IntPtr share, int[] attribs);

    const uint GL_VENDOR = 0x1F00, GL_RENDERER = 0x1F01, GL_VERSION = 0x1F02;

    static string Str(uint name) {
        IntPtr p = glGetString(name);
        return p == IntPtr.Zero ? "" : (Marshal.PtrToStringAnsi(p) ?? "");
    }

    // Devolve "OK|versão|placa" ou "FALTA|versão|placa".
    public static string Check() {
        // WS_POPUP | WS_CLIPSIBLINGS | WS_CLIPCHILDREN, sem WS_VISIBLE: nunca aparece.
        IntPtr hwnd = CreateWindowExW(0, "STATIC", "iss-opengl-check", 0x86000000u,
                                      0, 0, 64, 64, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero);
        if (hwnd == IntPtr.Zero) throw new Exception("CreateWindowEx " + Marshal.GetLastWin32Error());
        IntPtr hdc = GetDC(hwnd);
        IntPtr legado = IntPtr.Zero, core = IntPtr.Zero;
        try {
            PIXELFORMATDESCRIPTOR pfd = new PIXELFORMATDESCRIPTOR();
            pfd.nSize = (ushort)Marshal.SizeOf(typeof(PIXELFORMATDESCRIPTOR));
            pfd.nVersion = 1;
            pfd.dwFlags = 0x4 | 0x20 | 0x1;   // DRAW_TO_WINDOW | SUPPORT_OPENGL | DOUBLEBUFFER
            pfd.iPixelType = 0;               // PFD_TYPE_RGBA
            pfd.cColorBits = 32;
            int fmt = ChoosePixelFormat(hdc, ref pfd);
            if (fmt == 0 || !SetPixelFormat(hdc, fmt, ref pfd)) return "FALTA|?|";
            legado = wglCreateContext(hdc);
            if (legado == IntPtr.Zero || !wglMakeCurrent(hdc, legado)) return "FALTA|?|";
            string versao = Str(GL_VERSION), placa = Str(GL_RENDERER);
            string vendor = Str(GL_VENDOR);
            if (placa.Length > 0 && vendor.Length > 0 && placa.IndexOf(vendor, StringComparison.OrdinalIgnoreCase) < 0)
                placa = vendor + " " + placa;

            // O jogo pede 3.3 core, como o SDL: sem wglCreateContextAttribsARB não dá.
            IntPtr f = wglGetProcAddress("wglCreateContextAttribsARB");
            long fv = f.ToInt64();
            if (fv == 0 || fv == 1 || fv == 2 || fv == 3 || fv == -1)
                return "FALTA|" + versao + "|" + placa;
            CreateContextAttribs criar = (CreateContextAttribs)Marshal.GetDelegateForFunctionPointer(f, typeof(CreateContextAttribs));
            int[] attribs = {
                0x2091, 3,      // WGL_CONTEXT_MAJOR_VERSION_ARB
                0x2092, 3,      // WGL_CONTEXT_MINOR_VERSION_ARB
                0x9126, 0x1,    // WGL_CONTEXT_PROFILE_MASK_ARB = CORE
                0
            };
            core = criar(hdc, IntPtr.Zero, attribs);
            if (core == IntPtr.Zero || !wglMakeCurrent(hdc, core)) return "FALTA|" + versao + "|" + placa;
            string v = Str(GL_VERSION);
            if (v.Length > 0) versao = v;
            int major = 0, minor = 0, i = 0;
            while (i < versao.Length && char.IsDigit(versao[i])) major = major * 10 + (versao[i++] - '0');
            if (i < versao.Length && versao[i] == '.') i++;
            while (i < versao.Length && char.IsDigit(versao[i])) minor = minor * 10 + (versao[i++] - '0');
            bool ok = major > 3 || (major == 3 && minor >= 3);
            return (ok ? "OK|" : "FALTA|") + versao + "|" + placa;
        } finally {
            wglMakeCurrent(IntPtr.Zero, IntPtr.Zero);
            if (core != IntPtr.Zero) wglDeleteContext(core);
            if (legado != IntPtr.Zero) wglDeleteContext(legado);
            ReleaseDC(hwnd, hdc);
            DestroyWindow(hwnd);
        }
    }
}
'@
    $r = [IssOpenGl]::Check()
    [Console]::Out.WriteLine($r)
    if ($r.StartsWith('OK|')) { exit 0 } else { exit 1 }
} catch {
    [Console]::Out.WriteLine("ERRO|$($_.Exception.Message)")
    exit 2
}
