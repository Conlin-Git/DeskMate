// Convert FBX in a separate process. The cache contains local geometry and textures only.
#import <Foundation/Foundation.h>
#include "ufbx.h"
#include <vector>
#include <algorithm>
#include <cmath>
#include <stdexcept>
#include <string>

static NSString *label(ufbx_string s) {
    if (!s.length) return @"";
    return [[NSString alloc] initWithBytes:s.data length:s.length encoding:NSUTF8StringEncoding] ?: @"";
}
static void save(NSData *data, NSURL *dir, NSString *name) {
    NSError *error = nil;
    if (![data writeToURL:[dir URLByAppendingPathComponent:name] options:NSDataWritingAtomic error:&error])
        throw std::runtime_error(error.localizedDescription.UTF8String);
}
template<class T> static NSData *bytes(const std::vector<T>& v) {
    return [NSData dataWithBytes:v.data() length:v.size()*sizeof(T)];
}
static NSArray *matrix(ufbx_matrix m) {
    NSMutableArray *a=[NSMutableArray array];
    for(int i=0;i<4;i++) { auto v=m.cols[i]; [a addObjectsFromArray:@[@(v.x),@(v.y),@(v.z),@(i==3 ? 1 : 0)]]; }
    return a;
}
struct Vertex {float v[8];};
struct Weights {float w[4];};
struct Indices {uint16_t i[4];};
static NSString *textureFile(ufbx_texture *tex, NSURL *src, NSURL *dir) {
    if (!tex) return @"";
    if (tex->file_textures.count) tex=tex->file_textures.data[0];
    NSString *name=[NSString stringWithFormat:@"tex-%u",tex->typed_id];
    if ([[NSFileManager defaultManager] fileExistsAtPath:[[dir URLByAppendingPathComponent:name] path]]) return name;
    NSData *data=nil;
    if(tex->content.size && tex->content.size < 128*1024*1024)
        data=[NSData dataWithBytes:tex->content.data length:tex->content.size];
    if(!data) {
        NSURL *base=src.URLByDeletingLastPathComponent.URLByResolvingSymlinksInPath;
        NSString *rel=[label(tex->relative_filename) stringByReplacingOccurrencesOfString:@"\\" withString:@"/"];
        for(NSString *path in @[rel,rel.lastPathComponent]) {
            if(!path.length || path.isAbsolutePath) continue;
            NSURL *u=[base URLByAppendingPathComponent:path].URLByStandardizingPath.URLByResolvingSymlinksInPath;
            if(![u.path hasPrefix:[base.path stringByAppendingString:@"/"]]) continue;
            NSNumber *size=nil; [u getResourceValue:&size forKey:NSURLFileSizeKey error:nil];
            if(size.unsignedLongLongValue > 128*1024*1024) continue;
            data=[NSData dataWithContentsOfURL:u];
            if(data) break;
        }
    }
    if (!data.length) return @"";
    save(data,dir,name); return name;
}
static void convert(ufbx_scene *scene, NSURL *src, NSURL *dir) {
    if(scene->nodes.count>65534) throw std::runtime_error("模型节点过多");
    std::vector<ufbx_matrix> bind(scene->nodes.count);
    for(auto node:scene->nodes) bind[node->typed_id]=node->node_to_world;
    for(auto cl:scene->skin_clusters) if(cl->bone_node) bind[cl->bone_node->typed_id]=cl->bind_to_world;
    NSMutableArray *nodes=[NSMutableArray array], *parts=[NSMutableArray array];
    for(auto node:scene->nodes) {
        auto world=bind[node->typed_id], local=world;
        if(node->parent) { auto inv=ufbx_matrix_invert(&bind[node->parent->typed_id]); local=ufbx_matrix_mul(&inv,&world); }
        [nodes addObject:@{@"name":label(node->name),@"parent":@(node->parent?(int)node->parent->typed_id:-1),@"local":matrix(local),@"inverse":matrix(ufbx_matrix_invert(&world)),@"joint":@(node->bone!=nullptr)}];
    }
    size_t total=0;
    for(auto node:scene->nodes) {
        auto mesh=node->mesh; if(!mesh) continue;
        auto skin=mesh->skin_deformers.count?mesh->skin_deformers.data[0]:nullptr;
        auto world=node->geometry_to_world;
        if(skin && skin->clusters.count) {
            auto cl=skin->clusters.data[0];world=ufbx_matrix_mul(&cl->bind_to_world,&cl->geometry_to_bone);
        }
        auto norm=ufbx_matrix_for_normals(&world);
        std::vector<uint32_t> tri(mesh->max_face_triangles*3);
        for(auto part:mesh->material_parts) {
            if(!part.num_triangles) continue;
            total+=part.num_triangles;
            if(total>3000000) throw std::runtime_error("模型超过三百万个三角面");
            std::vector<Vertex> vertices; std::vector<Weights> weights; std::vector<Indices> ids;
            std::vector<uint32_t> indices,lookup(mesh->num_indices,UINT32_MAX);
            for(auto fi:part.face_indices) {
                auto count=ufbx_triangulate_face(tri.data(),tri.size(),mesh,mesh->faces.data[fi]);
                for(size_t k=0;k<count*3;k++) {
                    uint32_t ix=tri[k]; auto &index=lookup[ix];
                    if(index==UINT32_MAX) {
                        auto p=ufbx_transform_position(&world,ufbx_get_vertex_vec3(&mesh->vertex_position,ix));
                        auto n=ufbx_vec3_normalize(ufbx_transform_direction(&norm,ufbx_get_vertex_vec3(&mesh->vertex_normal,ix)));
                        auto uv=mesh->vertex_uv.exists?ufbx_get_vertex_vec2(&mesh->vertex_uv,ix):ufbx_vec2{};
                        index=(uint32_t)vertices.size();
                        vertices.push_back({{(float)p.x,(float)p.y,(float)p.z,(float)n.x,(float)n.y,(float)n.z,(float)uv.x,(float)uv.y}});
                        if(skin) {
                            Weights w={}; Indices b={}; float sum=0;
                            auto vi=mesh->vertex_indices.data[ix];
                            if(vi<skin->vertices.count) {
                                auto sv=skin->vertices.data[vi];
                                for(unsigned j=0;j<std::min(4u,sv.num_weights);j++) {
                                    auto sw=skin->weights.data[sv.weight_begin+j];
                                    b.i[j]=skin->clusters.data[sw.cluster_index]->bone_node->typed_id;
                                    w.w[j]=(float)sw.weight;sum+=w.w[j];
                                }
                            }
                            if(sum>0) for(auto &value:w.w)value/=sum;
                            else {b.i[0]=node->typed_id;w.w[0]=1;}
                            weights.push_back(w); ids.push_back(b);
                        }
                    }
                    indices.push_back(index);
                }
            }
            NSString *name=[NSString stringWithFormat:@"mesh-%lu",(unsigned long)parts.count];
            save(bytes(vertices),dir,[name stringByAppendingString:@".vertex"]);
            save(bytes(indices),dir,[name stringByAppendingString:@".tri"]);
            if(skin){save(bytes(weights),dir,[name stringByAppendingString:@".weight"]);save(bytes(ids),dir,[name stringByAppendingString:@".bone"]);}
            auto mat=part.index<node->materials.count?node->materials.data[part.index]:nullptr;
            auto map=mat?mat->fbx.diffuse_color:ufbx_material_map{};
            auto c=map.has_value?map.value_vec3:ufbx_vec3{{0.8,0.8,0.8}};
            [parts addObject:@{@"name":name,@"vertices":@(vertices.size()),@"triangles":@(indices.size()/3),@"skin":@(skin!=nullptr),@"color":@[@(c.x),@(c.y),@(c.z)],@"texture":textureFile(map.texture,src,dir)}];
        }
    }
    if(!parts.count) throw std::runtime_error("FBX 没有可显示的网格");
    NSError *err=nil;
    NSDictionary *obj=@{@"nodes":nodes,@"parts":parts};
    NSData *json=[NSJSONSerialization dataWithJSONObject:obj options:0 error:&err];
    if(!json) throw std::runtime_error("FBX 包含无效变换");
    save(json,dir,@"model.json");
}
int main(int argc,char **argv) { @autoreleasepool {
    if(argc!=3)return 2;
    ufbx_load_opts opt={};
    opt.target_axes=ufbx_axes_right_handed_y_up;opt.target_unit_meters=1;
    opt.generate_missing_normals=true;opt.ignore_animation=true;
    opt.temp_allocator.memory_limit=768ULL<<20;opt.result_allocator.memory_limit=768ULL<<20;
    ufbx_error err={}; auto s=ufbx_load_file(argv[1],&opt,&err);
    if(!s){fprintf(stderr,"FBX: %s\n",err.description.data);return 1;}
    try {convert(s,[NSURL fileURLWithPath:@(argv[1])],[NSURL fileURLWithPath:@(argv[2])]);}
    catch(const std::exception& e){fprintf(stderr,"%s\n",e.what());ufbx_free_scene(s);return 1;}
    ufbx_free_scene(s);return 0;
}}
