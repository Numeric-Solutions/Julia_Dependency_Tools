# https://juliacollections.github.io/AbstractTrees.jl/stable/


# In this example we will imagine a dependency tree where we have a binary object
# that depends on library A and B, and library A depends on library C:
#
# binary
# ├─ libA
# │  └─ libC
# └─ libB

using AbstractTrees
include("functions.jl")

# define a structure to 
mutable struct DepNode
    name::String                            # dependency name
    path::String                            # path to dependency
    children::Vector{DepNode}               # 'all trees must define children'
    DepNode(name, path) = new(name, path, DepNode[])    # add a method to add nodes
end

# Using AbstractTrees involves implementing the abstract tree interface which
# requires defining the function AbstractTrees.children for an object.
AbstractTrees.children(node::DepNode) = node.children

# is defined in ~/.julia/packages/AbstractTrees/Ftf8W/src/printing.jl
# here, we overload the printnode function, which is called by print_tree()
AbstractTrees.printnode(io::IO, node::DepNode) = print(io, "$(node.name) → $(node.path)")

# add first node
root = DepNode("binary", "/usr/bin/binary")

# Let's say 'libA' and 'libB' are direct dependencies
push!(root.children, DepNode("libA", "/usr/lib/libA.so"))
push!(root.children, DepNode("libB", "/usr/lib/libB.so"))

# Now, suppose 'libA' depends on 'libC'
push!(root.children[1].children, DepNode("libC", "/usr/lib/libC.so"))

# here is how you reference root.children[1] ("libA") by name
i = findfirst(child -> child.name == "libA", root.children)
push!(root.children[i].children, DepNode("libD", "/usr/lib/libD.so"))

# print out the tree structure
print_tree(root)

# Use a list comprehension with a tree iterator to collect all paths
Vnames = [node.name for node ∈ PreOrderDFS(root)]
Vpaths = [node.path for node ∈ PreOrderDFS(root)]

# put it into a DataFrame
df = DataFrame(name=Vnames, path=Vpaths)

# try to find all the dependencies for a test file
pth  = "/home/nathan/Qt6_Deploy_Complete/usr/bin/Qt6_CMake_Deploy"
isfile(pth)
name = splitdir(pth)[end]

bintree  = build_dep_tree(name, pth)
print_tree(bintree)

# get a list of paths (make sure to remove pth)
vall = unique([node.path for node ∈ PreOrderDFS(bintree)]) |> v->filter!(vᵢ->vᵢ!=pth, v)

# get a list from just ldd
vldd = unique(ldd(pth).pth)

# are all the paths in vlld also in vall?
all(vldd .∈ [vall])

# are all the paths in vall in vldd?
all(vall .∈ [vldd])

sort(vall) == sort(vldd)

# let's double check this:
df = ldd(pth)
Ni = nrow(df)
for i ∈ 1:Ni
    println(i)
    nameᵢ = df.dep[i]
    pthᵢ  = df.pth[i]
    dfᵢ   = ldd(pthᵢ)
    isempty(dfᵢ) && continue

    if !all(dfᵢ.dep .∈ [df.dep])
      @warn "Additional dependency found in $(nameᵢ)"
    end
end
# apparently ldd finds all dependencies