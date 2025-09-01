using DataFrames

# recursively list all the shared libraries that the dynamic loader would load for the target binary
function ldd(pth::String)
    # Ensure the path is absolute.
    pth = isabspath(pth) ? pth : abspath(pth)

    # run ldd on pth and split output
    vstr = read(`ldd $pth`, String) |> str->split(str, '\n')

    # Filter out irrelevant lines.
    regexfilter = r"linux-vdso|ld-linux|statically linked|not found"
    filter!(line -> !isempty(line) && !contains(line, regexfilter), vstr)
    
    # If no dependencies are found after filtering, return an empty DataFrame.
    isempty(vstr) && return DataFrame()

    # create a dataframe to hold dependencies
    deps, paths, addrs = repeat([Vector{String}(undef, length(vstr))], 3)
    df = DataFrame(dep=deps, pth=paths, addr=addrs)
    metadata!(df, "path", pth, style=:note)

    rexp = r"\t?([\w\.\-+]+)\s+=>\s+([\w\./\-+]+)\s+\(([\w]+)\)"
    # for line in vstr
    for i ∈ eachindex(vstr)
      m = match(rexp, vstr[i])
      isnothing(m) && error("Could not parse ldd output line for '$pth': $line")
      df[i, :] = String.(m.captures)
    end

    return sort(df, :dep)
end

# use lldtre to get startup dependencies
function lddtree(pth)

  # Check if pth is an executable
  (isfile(APP) && isexecutable(APP)) || error("ERROR: $APP is not executable")

  pth = abspath(pth)        # make sure pth is an absolute path
  app = splitpath(pth)[end] # get executable name

  # call lddtree and convert to Vector{String}
  vstr = String.(read(`lddtree -l $pth`, String) |> str->split(str, '\n'))

  # remove executable and other irrelevant elements
  regexfilter = Regex("linux-vdso|ld-linux|statically linked|not found|$(app)")
  filter!(line -> !isempty(line) && !contains(line, regexfilter), vstr)

  # Remove version info
  regexp = r" \(.*\)"
  vlib = abspath.(sort(unique(replace.(vstr, regexp => ""))))

  # throw an error if any of the output paths are invalid
  all(isfile.(vlib)) || error("Invalid output paths: $(vlib[.!isfile.(vlib)])")

  return vlib
end

# find elements in v₁ that are not in v₂
function vnotinv(v₁,v₂)
  xᵢ = v₁ .∈ [Set(v₂)]
  return v₁[.!xᵢ]
end

# Check if required tools are installed
function check_install_tool(tool::String, package::String)
  if !success(pipeline(`which $tool`, stdout=devnull, stderr=devnull))
    println("Please install $package for $tool:")
    println("\tsudo apt-get update")
    println("\tsudo apt-get install -y $package")
  else
    println("$tool is installed")
  end
end

# verify that ldd actually did find all the sub-dependencies
function checkldd(df)
  Ni = nrow(df)
  for i ∈ 1:Ni
    println(i)
    nameᵢ = df.dep[i]
    pthᵢ  = df.pth[i]
    dfᵢ   = ldd(pthᵢ)
    isempty(dfᵢ) && continue

    if !all(dfᵢ.dep .∈ [df.dep])
      @warn "Additional dependency found in $(nameᵢ)"
      return false
    end
  end
# apparently ldd finds all dependencies
end

# Run strace, ignoring app exit status (writes the contents of of strace to STRACE_LOG)
function stracelog(APP, APP_ARGS, STRACE_LOG)
  strace_cmd = `strace -f -e trace=openat,open,stat,statx,access,readlink -o $STRACE_LOG $APP $APP_ARGS`
  try
    run(strace_cmd)
  catch e
    if e isa Base.ProcessFailedException
      ret = e.procs[1].exitcode
    else
      rethrow(e)
    end
  end

  strace_content = read(STRACE_LOG, String)
  so_pattern = r"\"(/[^\"]+\.so(?:[.0-9a-zA-Z_-]+)?)\""
  vruntimelibs = sort(unique([m.captures[1] for m in eachmatch(so_pattern, strace_content)]))

  return vruntimelibs
end

# same as above, but it does not write STRACE_LOG
function strace(APP, APP_ARGS)

  cmd = `strace -f -e trace=openat,open,stat,statx,access,readlink $APP $APP_ARGS`
  p, proc, strace_content = Pipe(), nothing, ""

  try
    # pipe strace's stderr to pipe (p), instead of -o $STRACE_LOG
    proc = run(pipeline(cmd, stderr=p, stdout=stdout), wait=false)
    close(p.in) # closes writable end of the pipe, which allows APP to execute

    strace_content = read(p, String) # is blocking; waits for EOF from pipe (i.e., waits for application to close) 
    wait(proc)  # this is here to synchronize with the process's completion
  catch e
    if e isa Base.IOError || (proc !== nothing && !success(proc))
      ret = proc !== nothing ? proc.exitcode : nothing
    else
      rethrow(e)
    end
  end

  so_pattern = r"\"(/[^\"]+\.so(?:[.0-9a-zA-Z_-]+)?)\""
  vruntimelibs = sort(unique([m.captures[1] for m in eachmatch(so_pattern, strace_content)]))
  return vruntimelibs
end
