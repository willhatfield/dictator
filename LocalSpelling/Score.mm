// Local, single-forward-pass preference check for MLX Qwen3-0.6B 4-bit.
// Only compare the first differing token of two supplied literals. Neither
// generation nor a tool interface is exposed. Only the fixed public prefix
// can be cached. Dictated content and learned operands never enter the cache.
#import <Foundation/Foundation.h>
#include <mlx/mlx.h>
#include <mlx/backend/metal/metal.h>
#if DICTATOR_PROFILE_METAL
#include <mlx/backend/metal/device.h>
#import <Metal/Metal.h>
#endif
#include <algorithm>
#include <array>
#include <chrono>
#include <cmath>
#include <fstream>
#include <iostream>
#include <stdexcept>
#include <unordered_map>
#include <vector>

namespace mx = mlx::core;
using Tokens = std::vector<int>;

class Encoder {
    struct Edge { int rank, id; };
    std::array<int,256> bytes;
    std::unordered_map<uint64_t,Edge> merges;
    NSRegularExpression *pattern;
    static uint64_t key(int a, int b) { return (uint64_t(a)<<32) | uint32_t(b); }

    void encodePart(NSString *part, Tokens &out) const {
        NSData *data = [part dataUsingEncoding:NSUTF8StringEncoding];
        if (data.length > 512) throw std::runtime_error("oversized piece");
        Tokens ids;
        const auto *p = static_cast<const unsigned char *>(data.bytes);
        for (size_t i=0; i<data.length; ++i) ids.push_back(bytes[p[i]]);
        while (ids.size() > 1) {
            int best = INT_MAX, next = 0;
            size_t which = 0;
            for (size_t i=1; i<ids.size(); ++i) {
                auto it = merges.find(key(ids[i-1], ids[i]));
                if (it != merges.end() && it->second.rank < best) {
                    best = it->second.rank;
                    next = it->second.id;
                    which = i;
                }
            }
            if (!which) break;
            ids[which-1] = next;
            ids.erase(ids.begin()+which);
        }
        out.insert(out.end(), ids.begin(), ids.end());
    }
public:
    explicit Encoder(const std::string &path) {
        std::ifstream file(path, std::ios::binary);
        file.read(reinterpret_cast<char *>(bytes.data()), sizeof(bytes));
        int tuple[3];
        merges.reserve(152000);
        int rank = 0;
        while (file.read(reinterpret_cast<char *>(tuple),sizeof(tuple))) {
            for (int id: tuple) if (id < 0 || id >= 151643) throw std::runtime_error("invalid pair");
            merges.emplace(key(tuple[0],tuple[1]), Edge{rank++,tuple[2]});
        }
        if (rank != 151387) throw std::runtime_error("invalid tokenizer");
        pattern = [NSRegularExpression regularExpressionWithPattern:
            @"(?i:'s|'t|'re|'ve|'m|'ll|'d)|[^\\r\\n\\p{L}\\p{N}]?\\p{L}+|\\p{N}| ?[^\\s\\p{L}\\p{N}]+[\\r\\n]*|\\s*[\\r\\n]+|\\s+(?!\\S)|\\s+"
            options:0 error:nullptr];
        if (!pattern) throw std::runtime_error("tokenizer pattern");
    }

    Tokens encode(NSString *text) const {
        NSString *value = [text precomposedStringWithCanonicalMapping];
        Tokens result;
        for (NSTextCheckingResult *hit in [pattern matchesInString:value options:0 range:NSMakeRange(0,value.length)]) {
            encodePart([value substringWithRange:hit.range],result);
        }
        return result;
    }

    Tokens prefix(NSString *system) const {
        // Only template code creates control IDs, never a substring of input.
        Tokens output{151644,8948,198};
        auto sys = encode(system);
        output.insert(output.end(),sys.begin(),sys.end());
        output.insert(output.end(),{151645,198,151644,872,198});
        return output;
    }

    Tokens prompt(NSString *system, NSString *data) const {
        auto output = prefix(system);
        auto user = encode(data);
        output.insert(output.end(),user.begin(),user.end());
        output.insert(output.end(),{151645,198,151644,77091,198,151667,271,151668,271});
        return output;
    }
};

class Qwen {
    std::unordered_map<std::string,mx::array> tensors;
    Tokens header;
    std::vector<mx::array> fixed;

    mx::array lookup(const mx::array &ids) const {
        auto rows = [&](const std::string &part) {
            return mx::take(tensors.at("model.embed_tokens." + part),ids,0);
        };
        return mx::dequantize(rows("weight"),rows("scales"),rows("biases"),64,4);
    }
    mx::array project(const mx::array &x, const std::string &prefix) const {
        return mx::quantized_matmul(x,tensors.at(prefix+".weight"),tensors.at(prefix+".scales"),
                                    tensors.at(prefix+".biases"),true,64,4);
    }
    mx::array norm(const mx::array &x, const std::string &path) const {
        return mx::fast::rms_norm(x,tensors.at(path+".weight"),1e-6f);
    }
public:
    explicit Qwen(const std::string &path): tensors(std::move(mx::load_safetensors(path).first)) {
        if (tensors.at("model.norm.weight").size() != 1024 || tensors.size() != 704)
            throw std::runtime_error("wrong architecture");
        std::vector<mx::array> weights;
        for (const auto &entry:tensors) weights.push_back(entry.second);
        mx::eval(weights);
    }

private:
    // The header is generated exclusively from the public process argument.
    // No request is accepted until these tensors are fully evaluated.
    mx::array forward(const Tokens &prompt, int offset, std::vector<mx::array> *save = nullptr) const {
        int n = (int)prompt.size() - offset;
        if (n <= 0 || prompt.size() > 256) throw std::runtime_error("prompt limit");
        auto x = lookup(mx::array(prompt.begin()+offset,{n},mx::int32));
        for (int layer=0; layer<28; ++layer) {
            const auto path = std::string("model.layers.") + std::to_string(layer) + ".";
            const auto attn = path + "self_attn.";
            auto h = norm(x,path+"input_layernorm");
            auto heads = [&](std::string kind, int count) {
                auto t = mx::reshape(project(h,attn+kind+"_proj"),{1,n,count,128});
                if (kind != "v") t = norm(t,attn+kind+"_norm");
                t = mx::transpose(t,{0,2,1,3});
                return kind == "v" ? t : mx::fast::rope(t,128,false,1000000.0f,1.0f,offset);
            };
            auto k = heads("k",8), v = heads("v",8);
            if (save) {
                save->push_back(k);
                save->push_back(v);
            } else if (offset) {
                k = mx::concatenate({fixed.at(2*layer),k},2);
                v = mx::concatenate({fixed.at(2*layer+1),v},2);
            }
            auto a = mx::fast::scaled_dot_product_attention(heads("q",16),k,v,
                                                          1.0f/std::sqrt(128.0f),-1,"causal");
            auto merged = mx::reshape(mx::transpose(a,{0,2,1,3}),{n,2048});
            x = mx::add(x,project(merged,attn+"o_proj"));
            auto y = norm(x,path+"post_attention_layernorm");
            const auto mlp = path + "mlp.";
            auto gate = project(y,mlp+"gate_proj");
            auto hidden = mx::multiply(mx::multiply(gate,mx::sigmoid(gate)),project(y,mlp+"up_proj"));
            x = mx::add(x,project(hidden,mlp+"down_proj"));
        }
        return x;
    }

public:
    void prepare(const Tokens &prefix) {
        if (!fixed.empty() || prefix.empty() || prefix.size() > 128) throw std::runtime_error("invalid header");
        header = prefix;
        forward(header,0,&fixed);
        mx::eval(fixed);
    }

    float margin(const Tokens &prompt, int original, int replacement) const {
        if (prompt.size() <= header.size() || !std::equal(header.begin(),header.end(),prompt.begin()))
            throw std::runtime_error("unexpected instruction");
        int offset = (int)header.size();
        auto x = forward(prompt,offset);
        int n = (int)prompt.size()-offset;
        // The embedding and output projection are tied in this checkpoint.
        auto last = norm(mx::slice(x,{n-1,0},{n,1024}),"model.norm");
        auto choices = lookup(mx::array({original,replacement},mx::int32));
        auto scores = mx::astype(mx::matmul(last,mx::transpose(choices)),mx::float32);
#if DICTATOR_PROFILE_METAL
        // Diagnostic build only. The profiling script groups the inference
        // into one buffer and compares its scores to the shipped worker.
        auto buffer = mx::metal::get_command_encoder(mx::default_stream(mx::Device::gpu)).get_command_buffer();
        id<MTLCommandBuffer> meter = (__bridge id<MTLCommandBuffer>)((void*)buffer);
        auto begin = std::chrono::steady_clock::now();
#endif
        mx::eval(scores);
#if DICTATOR_PROFILE_METAL
        if (meter && meter.status >= MTLCommandBufferStatusCommitted) [meter waitUntilCompleted];
        if (!meter || meter.status != MTLCommandBufferStatusCompleted || meter.GPUStartTime <= 0 ||
            meter.GPUEndTime <= meter.GPUStartTime) throw std::runtime_error("Metal timing unavailable");
        const double wall = std::chrono::duration<double>(std::chrono::steady_clock::now()-begin).count();
        std::cerr << "TIMING " << (meter.GPUEndTime-meter.GPUStartTime)*1000 << " " << wall*1000 << std::endl;
#endif
        return scores.data<float>()[1]-scores.data<float>()[0];
    }
};

static NSString *field(NSDictionary *object, NSString *key, size_t maximum) {
    id value = object[key];
    if (![value isKindOfClass:NSString.class] || [(NSString *)value lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > maximum)
        throw std::runtime_error("invalid operand");
    return value;
}

static void check(NSString *line, const Encoder &encoder, const Qwen &model) {
    id object = [NSJSONSerialization JSONObjectWithData:[line dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nullptr];
    if (![object isKindOfClass:NSDictionary.class]) throw std::runtime_error("invalid request");
    auto system = field(object,@"system",640);
    auto context = field(object,@"input",640);
    auto supplement = field(object,@"supplement",192);
    auto original = encoder.encode(field(object,@"original",84));
    auto replacement = encoder.encode(field(object,@"replacement",84));
    if (original == replacement || original.empty() || replacement.empty()) throw std::runtime_error("empty contrast");
    original.push_back(151645);
    replacement.push_back(151645);
    auto extra = encoder.encode(supplement);
    if (extra.size()>96) throw std::runtime_error("supplement limit");
    auto prompt = encoder.prompt(system,[context stringByAppendingString:supplement]);
    size_t i=0;
    while (original[i] == replacement[i]) prompt.push_back(original[i++]);
    float value = model.margin(prompt,original[i],replacement[i]);
    if (!std::isfinite(value)) throw std::runtime_error("nonfinite result");
    std::cout << "{\"margin\":" << value << ",\"tokens\":" << extra.size()
              << ",\"total\":" << prompt.size() << "}" << std::endl;
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        if (argc != 3 && argc != 4) return 1;
        try {
            NSString *path = [[NSString stringWithUTF8String:argv[1]] stringByDeletingLastPathComponent];
            NSString *library = [path stringByAppendingPathComponent:@"mlx.metallib"];
            if (!library || ![[NSFileManager defaultManager] isReadableFileAtPath:library]) return 1;
            mx::metal::set_metallib_path(library.fileSystemRepresentation);
            Encoder encoder(argv[2]);
            Qwen model(argv[1]);
            if (argc == 4) {
                NSString *instruction = [NSString stringWithUTF8String:argv[3]];
                if (!instruction || instruction.length > 640) return 1;
                model.prepare(encoder.prefix(instruction));
                model.margin(encoder.prompt(instruction,@"Test."),32,33);
            } else {
                model.margin({151644,8948,198,151645,198,151644,77091,198},32,33);
            }
            std::cout << "ready" << std::endl;
            std::string line;
            while (std::getline(std::cin,line)) {
                @autoreleasepool {
                    try {
                        if (line.size()>4096) throw std::runtime_error("limit");
                        check([NSString stringWithUTF8String:line.c_str()],encoder,model);
                    } catch (const std::exception &) { std::cout << "skip" << std::endl; }
                }
            }
        } catch (const std::exception &error) {
            std::cerr << "Private spelling worker unavailable: " << error.what() << std::endl;
            return 1;
        }
    }
    return 0;
}
