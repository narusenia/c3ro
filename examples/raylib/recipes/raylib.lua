-- raylib 5.5 with CMake, plus the C3 bindings from c3lang/vendor
local src, out = c3ro.source_dir, c3ro.out_dir
c3ro.run("cmake", { "-S", src, "-B", out .. "/b", "-DCMAKE_BUILD_TYPE=Release",
  "-DBUILD_EXAMPLES=OFF", "-DCUSTOMIZE_BUILD=OFF", "-DCMAKE_OSX_DEPLOYMENT_TARGET=12.0" })
c3ro.run("cmake", { "--build", out .. "/b", "--parallel" })
c3ro.run("curl", { "-fsSL", "-o", out .. "/raylib.c3i",
  "https://raw.githubusercontent.com/c3lang/vendor/main/libraries/raylib55.c3l/raylib.c3i" })

local link = { "raylib" }
if c3ro.target.os == "macos" then
  for _, f in ipairs({ "Cocoa", "OpenGL", "CoreVideo", "IOKit" }) do link[#link + 1] = f .. ".framework" end
else
  link[#link + 1] = "m"
end
return {
  provides = "raylib",
  version = "5.5",
  sources = { out .. "/raylib.c3i" },
  linked_libs = { out .. "/b/raylib/libraylib.a" },
  link = link,
}
