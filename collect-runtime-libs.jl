using DataFrames, DelimitedFiles
# using BenchmarkTools
# using Base:pipeline
include("functions.jl")


APP  = "/home/nathan/Qt6_Deploy_Complete/usr/bin/Qt6_CMake_Deploy"
APP_ARGS = ""


# Setup output directory
# if OUTDIR is defined, use that; otherwise, use ./dep-scan
OUTDIR = "./dep-scan"
rm(OUTDIR, force=true, recursive=true)
mkpath(OUTDIR)

# Install required tools if needed
check_install_tool("ldd",     "pax-utils")
check_install_tool("lddtree", "pax-utils")
check_install_tool("strace",  "strace")

# get the startup dependencies and write results to a file
vstartup  = lddtree(APP)
dfstartup = ldd(APP)

# a few checks to make sure vstartup and dfstartup are valid
all(isfile.(vstartup))
all(isfile.(dfstartup.pth))
vnotinv(vstartup,       dfstartup.pth)
vnotinv(dfstartup.pth,  vstartup)
sort(dfstartup.pth) == sort(vstartup)

vstartup[.!(vstartup .∈ [Set(dfstartup.pth)])]

# run strace to get libraries called during runtime
# vruntimelibs  = strace(APP, APP_ARGS, "$OUTDIR/strace.txt")
vruntimelibs = strace(APP, APP_ARGS)

# Calculate dlopen-only libs (runtime minus startup)
dlopen_only = vruntimelibs[.!(vruntimelibs .∈ [Set(vstartup)])]
writedlm("$OUTDIR/dlopen_only_libs2.txt", dlopen_only, '\n')

# Union of all libs
all_libs = sort(unique(vcat(vstartup, vruntimelibs)))
writedlm("$OUTDIR/all_libs.txt2", all_libs, '\n')

success(pipeline(`which dpkg`, stdout=devnull, stderr=devnull)) || error("package dpkg not found")

vdpkg = Vector{String}(undef, length(all_libs))
for i ∈ eachindex(all_libs)
  try
    vdpkg[i] = read(pipeline(`dpkg -S $(all_libs[i])`, stderr=devnull), String)
  catch
    vdpkg[i] = ""
  end
end

packages = String[]
for lib in all_libs
  try
    output = read(pipeline(`dpkg -S $lib`, stderr=devnull), String)
    # Extract package name (before the colon)
    if !isempty(output)
      pkg = split(strip(output), ':')[1]
      push!(packages, pkg)
    end
  catch
    # Ignore files that don't belong to any package
  end
end
packages = sort(unique(packages))

# Map files to packages if dpkg is available
packages = String[]
if success(pipeline(`which dpkg`, stdout=devnull, stderr=devnull))
  for lib in all_libs
    try
      output = read(pipeline(`dpkg -S $lib`, stderr=devnull), String)
      # Extract package name (before the colon)
      if !isempty(output)
        pkg = split(strip(output), ':')[1]
        push!(packages, pkg)
      end
    catch
      # Ignore files that don't belong to any package
    end
  end
  packages = sort(unique(packages))
end

open(joinpath(OUTDIR, "packages.txt"), "w") do f
  for pkg in packages
    println(f, pkg)
  end
end

# TASHE ##############################################################3




# Run strace, ignoring app exit status
# strace_cmd = `strace -f -e trace=openat,open,stat,statx,access,readlink -o $STRACE_LOG $APP $APP_ARGS`
# ret = 0
# try
#   run(strace_cmd)
# catch e
#   if e isa Base.ProcessFailedException
#     ret = e.procs[1].exitcode
#   else
#     rethrow(e)
#   end
# end
# println("App exited with status $ret (this is fine).")

strace(STRACE_LOG*"2", APP, APP_ARGS)

println("[3/4] Extracting .so files actually touched at runtime...")

# Read strace log and extract .so paths
# runtime_libs = String[]
# if isfile(STRACE_LOG)
#   strace_content = read(STRACE_LOG, String)
#   # Match .so files with optional version suffixes
#   so_pattern = r"\"(/[^\"]+\.so(?:[.0-9a-zA-Z_-]+)?)\""
#   for match in eachmatch(so_pattern, strace_content)
#     push!(runtime_libs, match.captures[1])
#   end
# end
# runtime_libs = sort(unique(runtime_libs))

# open(joinpath(OUTDIR, "runtime_libs.txt"), "w") do f
#   for lib in runtime_libs
#     println(f, lib)
#   end
# end

# the above can be written as
strace_content = read(STRACE_LOG, String)
so_pattern = r"\"(/[^\"]+\.so(?:[.0-9a-zA-Z_-]+)?)\""
vruntimelibs = sort(unique([m.captures[1] for m in eachmatch(so_pattern, strace_content)]))
# runtime_libs == vruntimelibs && all(runtime_libs .== vruntimelibs)
writedlm("$OUTDIR/runtime_libs.txt", vruntimelibs, '\n')

println("[4/4] Building reports...")

# Calculate dlopen-only libs (runtime minus startup)
startup_set = Set(vstartup)
dlopen_only = [lib for lib in runtime_libs if lib ∉ startup_set]
open(joinpath(OUTDIR, "dlopen_only_libs.txt"), "w") do f
  for lib in dlopen_only
    println(f, lib)
  end
end

# Union of all libs
all_libs = sort(unique(vcat(vstartup, runtime_libs)))
open(joinpath(OUTDIR, "all_libs.txt"), "w") do f
  for lib in all_libs
    println(f, lib)
  end
end

# Map files to packages if dpkg is available
packages = String[]
if success(pipeline(`which dpkg`, stdout=devnull, stderr=devnull))
  for lib in all_libs
    try
      output = read(pipeline(`dpkg -S $lib`, stderr=devnull), String)
      # Extract package name (before the colon)
      if !isempty(output)
        pkg = split(strip(output), ':')[1]
        push!(packages, pkg)
      end
    catch
      # Ignore files that don't belong to any package
    end
  end
  packages = sort(unique(packages))
end
open(joinpath(OUTDIR, "packages.txt"), "w") do f
  for pkg in packages
    println(f, pkg)
  end
end

println()
println("Reports written in $OUTDIR:")
println("  - vstartup.txt         (DT_NEEDED transitive at startup)")
println("  - runtime_libs.txt         (observed at runtime via strace)")
println("  - dlopen_only_libs.txt     (likely plugin/feature-triggered)")
println("  - all_libs.txt             (union)")
println("  - packages.txt             (apt packages owning those files)")
println()
println("Tip: Install on target with: sudo apt-get install \$(cat $OUTDIR/packages.txt)")