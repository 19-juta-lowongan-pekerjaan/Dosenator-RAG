# Mengambil source llama.cpp (engine yang menjalankan arsitektur RWKV-V7) ke native/llama.cpp.
# Versi dikunci ke commit yang sudah diuji dengan aplikasi ini.
$ErrorActionPreference = 'Stop'
$commit = '0f8f3d7b93ffb4db5b0ab5b159fe94b13d6593c9'
$dir = Join-Path $PSScriptRoot 'llama.cpp'
if (Test-Path (Join-Path $dir 'CMakeLists.txt')) { Write-Host "llama.cpp sudah ada di $dir"; exit 0 }
git init $dir
git -C $dir remote add origin https://github.com/ggml-org/llama.cpp.git
git -C $dir fetch --depth 1 origin $commit
git -C $dir checkout FETCH_HEAD
Write-Host "llama.cpp $commit siap."
