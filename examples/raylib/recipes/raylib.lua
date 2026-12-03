-- raylib 5.5 with CMake, plus the C3 bindings from c3lang/vendor
local src, out = c3ro.source_dir, c3ro.out_dir
c3ro.run("cmake", { "-S", src, "-B", out .. "/b", "-DCMAKE_BUILD_TYPE=Release",
  "-DBUILD_EXAMPLES=OFF", "-DCUSTOMIZE_BUILD=OFF", "-DCMAKE_OSX_DEPLOYMENT_TARGET=12.0" })
-- Visual Studio generators build several configurations; --config picks Release (ignored by make)
c3ro.run("cmake", { "--build", out .. "/b", "--parallel", "--config", "Release" })
c3ro.run("curl", { "-fsSL", "-o", out .. "/raylib.c3i",
  "https://raw.githubusercontent.com/c3lang/vendor/main/libraries/raylib55.c3l/raylib.c3i" })

-- the binding declares RLTraceLogCallback only for some targets (@feat); drop its one user elsewhere
if not (c3ro.target.os == "macos" and c3ro.target.arch == "aarch64") then
  local f = assert(io.open(out .. "/raylib.c3i"))
  local text = f:read("a"):gsub("fn void set_trace_log_callback[^\n]*\n", "")
  f:close()
  f = assert(io.open(out .. "/raylib.c3i", "w"))
  f:write(text)
  f:close()
end

local link = { "raylib" }
local lib = out .. "/b/raylib/libraylib.a"
if c3ro.target.os == "macos" then
  for _, f in ipairs({ "Cocoa", "OpenGL", "CoreVideo", "IOKit" }) do link[#link + 1] = f .. ".framework" end
elseif c3ro.target.os == "windows" then
  lib = out .. "/b/raylib/Release/raylib.lib"
  for _, l in ipairs({ "opengl32", "gdi32", "winmm", "user32", "shell32" }) do link[#link + 1] = l end
else
  link[#link + 1] = "m"
end
return {
  provides = "raylib",
  version = "5.5",
  sources = { out .. "/raylib.c3i" },
  linked_libs = { lib },
  link = link,
}
