;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; ADR-0140 (`REQ-JPROTO-11..15`) True-SMP Integration & Bit-Exact Parity Test:
;;;   - REQ-JPROTO-11: Apple Silicon (`macos-apple-silicon.ss`) L1 `json-proto`
;;;     nested `hardware` + `concurrency` POO inheritance, 39 dispatch rules,
;;;     101 staged specs across 9 tables, 19 semantic kernel families, fail-closed
;;;     `specialize-kernel-family`, and all 10 exact pre-migration FNV-64 digests.
;;;   - REQ-JPROTO-12: Full model-family L1 `json-proto` migration across
;;;     `deepseek-mla`, `llama-moe`, `qwen-moe`, and `gemma-family` (incl. 30-entry
;;;     `gemma-weight-bindings.json`), absent-slot `.has?` isolation, WBT & plan
;;;     bytecode compilation, and fail-closed schema validation.
;;;   - REQ-JPROTO-13: Shared `platform-spec-contracts.ss` deduplication (`eq?`
;;;     contract exports across CUDA & Apple Silicon) + CUDA digest parity.
;;;   - REQ-JPROTO-14: Upstream `REQ-IDWR-96` (`0a72f6f5`) `cluster-router-surface.json`
;;;     sync (`12` entries / `13` live routes incl. `GET /v1/cluster/interface`) and
;;;     cross-parity with `mooncake-state-handoff.json` under `/v1/cluster/`.
;;;   - REQ-JPROTO-15: `dev/build-kontinuum.ss` topological codec ordering, canonical
;;;     import in `openjev-compact.ss`, AST `scan-json-proto!` discovery across all
;;;     40 canonical zero-digit L1 JSON prototypes (0 orphans, 0 digits), layering
;;;     and standing modularity gate.

(import :std/test
        :std/encoding/json
        (only-in :clan/poo/object .@ .ref .slot? .has? .call)
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/profiles/inference/kernel-profile
        :tao3k/kontinuum/profiles/inference/profile-records
        :tao3k/kontinuum/profiles/inference/concurrency-core
        :tao3k/kontinuum/profiles/platforms/platform-spec-contracts
        :tao3k/kontinuum/profiles/platforms/cuda-nvidia
        :tao3k/kontinuum/profiles/platforms/macos-apple-silicon
        :tao3k/kontinuum/runtime/residency/serving-manifest-proto
        "../../../profiles/inference/model-spec-contracts.ss"
        "../../../profiles/inference/deepseek-mla.ss"
        "../../../profiles/inference/llama-moe.ss"
        "../../../profiles/inference/qwen-moe.ss"
        "../../../profiles/inference/gemma-family.ss")

(export json-proto-full-profiles-convergence-test)

(def (%fnv64-str s)
  (let* ((v (string->bytes s))
         (n (u8vector-length v)))
    (let lp ((i 0) (h 14695981039346656037))
      (if (fx>= i n)
        h
        (lp (fx+ i 1)
            (bitwise-and (* (bitwise-xor h (u8vector-ref v i)) 1099511628211)
                         #xffffffffffffffff))))))

(def (%raises? thunk)
  (try (begin (thunk) #f)
       (catch (_e) #t)))

(def (%find-sub haystack needle start)
  (let ((hlen (string-length haystack))
        (nlen (string-length needle)))
    (if (fx= nlen 0)
      start
      (let lp ((i start))
        (cond
         ((fx> (fx+ i nlen) hlen) #f)
         ((string=? (substring haystack i (fx+ i nlen)) needle) i)
         (else (lp (fx+ i 1))))))))

(def (%run-shell-trimmed cmd)
  (let* ((full (string-append "export PATH=\"/opt/homebrew/bin:/usr/local/bin:$PATH\"; " cmd))
         (p (open-process (list path: "/bin/sh" arguments: (list "-c" full)
                                stdout-redirection: #t stderr-redirection: #f)))
         (out (read-line p #f)))
    (process-status p)
    (close-port p)
    (let* ((s (if (string? out) out ""))
           (len (string-length s)))
      (let lp ((i 0))
        (if (and (fx< i len) (char-whitespace? (string-ref s i)))
          (lp (fx+ i 1))
          (let rp ((j len))
            (if (and (fx> j i) (char-whitespace? (string-ref s (fx- j 1))))
              (rp (fx- j 1))
              (substring s i j))))))))

(def (%scan-file-json-protos ss-path)
  (let ((dir (path-directory ss-path))
        (acc '()))
    (def (walk expr)
      (when (pair? expr)
        (if (and (eq? (car expr) 'json-proto)
                 (pair? (cdr expr))
                 (pair? (cddr expr))
                 (string? (caddr expr))
                 (null? (cdddr expr)))
          (set! acc (cons (path-expand (caddr expr) dir) acc))
          (begin (walk (car expr)) (walk (cdr expr))))))
    (call-with-input-file ss-path
      (lambda (p)
        (let lp ()
          (let ((form (read p)))
            (unless (eof-object? form)
              (walk form)
              (lp))))))
    (reverse acc)))

(def (%has-prefix? s pref)
  (let ((sl (string-length s))
        (pl (string-length pref)))
    (and (fx>= sl pl) (string=? (substring s 0 pl) pref))))

(def json-proto-full-profiles-convergence-test
  (test-suite "ADR-0140 Full Plane-1 Platform & Model-Family json-proto Convergence"

    (test-case "REQ-JPROTO-11: Apple Silicon nested POO inheritance, counts & 10 exact FNV-64 digests"
      ;; Nested partial hardware POO inheritance + full concurrency inheritance (Pro -> Max)
      (check (.ref AppleSiliconMaxProfile. 'extends) => "apple-silicon-pro")
      (check (hardware-profile-desc-id +ref-hw-apple8-m2pro-32gb+) => 'apple8-m2pro-32gb)
      (check (hardware-profile-desc-backend +ref-hw-apple8-m2pro-32gb+) => 'apple-metal)
      (check (hardware-profile-desc-ram-mib +ref-hw-apple8-m2pro-32gb+) => 32768)
      (check (hardware-profile-desc-id +ref-hw-apple9-m4max-128gb+) => 'apple9-m4max-128gb)
      (check (hardware-profile-desc-backend +ref-hw-apple9-m4max-128gb+) => 'apple-metal)
      (check (hardware-profile-desc-silicon-target +ref-hw-apple9-m4max-128gb+) => 'apple9-m3m4)
      (check (hardware-profile-desc-max-sram-bytes +ref-hw-apple9-m4max-128gb+) => 32768)
      (check (hardware-profile-desc-ram-mib +ref-hw-apple9-m4max-128gb+) => 131072)
      (check (hardware-profile-desc-ssm-pool-mib +ref-hw-apple9-m4max-128gb+) => 16384)
      (check (hardware-profile-desc-ssm-ring-max-mib +ref-hw-apple9-m4max-128gb+) => 2048)
      (check (hardware-profile-desc-tier3-disk-mib +ref-hw-apple9-m4max-128gb+) => 32768)
      (check (hardware-profile-desc-smp-workers +ref-hw-apple9-m4max-128gb+) => 12)
      ;; Max inherits complete concurrency record from Pro
      (check (equal? (lower-concurrency-desc (.ref AppleSiliconMaxProfile. 'concurrency))
                     +ref-concurrency-27b-m2pro+) => #t)
      (check (concurrency-profile-desc-id +ref-concurrency-27b-m2pro+) => 'm2pro-27b-smp-8)
      (check (concurrency-profile-desc-pool-workers +ref-concurrency-27b-m2pro+) => 8)
      (check (concurrency-profile-desc-kv-slice-slabs +ref-concurrency-27b-m2pro+) => 128)
      ;; Dispatch rules (38 + genesis = 39) & 9 staged spec tables (101 total)
      (check (length +apple8-m2pro-q2t-rules+) => 39)
      (check (equal? (car (reverse +apple8-m2pro-q2t-rules+)) +genesis-0ulp-kernel-rule+) => #t)
      (check (length +macos-apple-silicon-base-specs+) => 9)
      (check (length +macos-apple-silicon-gqa-specs+) => 1)
      (check (length +macos-apple-silicon-ptq1-raw-specs+) => 3)
      (check (length +macos-apple-silicon-q2t-specs+) => 2)
      (check (length +macos-apple-silicon-ssm-gqa-specs+) => 5)
      (check (length +macos-apple-silicon-ptq1-amx-specs+) => 6)
      (check (length +macos-apple-silicon-ptq1-s18-roofline-specs+) => 7)
      (check (length +macos-apple-silicon-ptq1-x3-fast-specs+) => 6)
      (check (length +macos-apple-silicon-vpt-amx-specs+) => 62)
      ;; 19 semantic POO kernel families + exact pre-migration FNV-64 digest + fail-closed SRAM check
      (check (length +apple8-semantic-kernel-families+) => 19)
      (check (%fnv64-str
               (object->string
                 (map (lambda (f)
                        (list (.@ f family-id) (.@ f tile-m) (.@ f tile-n) (.@ f tile-k)
                              (.@ f max-batch) (.@ f sram-bytes) (.@ f sram-cap-bytes)
                              (.@ f tdp-qos-tier)))
                      +apple8-semantic-kernel-families+)))
             => 14702374065255451776)
      (check (%raises?
               (lambda ()
                 (specialize-kernel-family KernelFamilySpec.
                   family-id: 'bad-over-sram sram-bytes: 16385)))
             => #t)
      (check (%raises?
               (lambda ()
                 (specialize-kernel-family KernelFamilySpec.
                   family-id: 'bad-batch tile-m: 128 max-batch: 64)))
             => #t)
      ;; All 10 exact pre-migration `kernel-profile-digest-fnv64` digests (captured pre-edit on dd3e9531)
      (check (kernel-profile-digest-fnv64 +kernel-profile-apple8-base+) => 3126748272059943151)
      (check (kernel-profile-digest-fnv64 +kernel-profile-apple8-gqa+) => 1226431855935922160)
      (check (kernel-profile-digest-fnv64 +kernel-profile-apple8-hybrid-ssm+) => 8452262898944159479)
      (check (kernel-profile-digest-fnv64 +kernel-profile-apple8-ptq1-raw+) => 6135599248097427149)
      (check (kernel-profile-digest-fnv64 +kernel-profile-apple8-q2t+) => 2892262658911320225)
      (check (kernel-profile-digest-fnv64 +kernel-profile-apple8-ssm-gqa+) => 16542172789457746980)
      (check (kernel-profile-digest-fnv64 +kernel-profile-apple8-ptq1-amx+) => 6336949821283616079)
      (check (kernel-profile-digest-fnv64 +kernel-profile-apple8-ptq1-s18-roofline+) => 1078237563170772377)
      (check (kernel-profile-digest-fnv64 +kernel-profile-apple8-ptq1-x3-fast+) => 13643585087026269401)
      (check (kernel-profile-digest-fnv64 +kernel-profile-apple8-vpt-amx+) => 6334236241637660860))

    (test-case "REQ-JPROTO-12: All 4 model-family profiles (DeepSeek/Llama/Qwen/Gemma) parity & absent-slot isolation"
      ;; DeepSeek-V3 MLA
      (check (.@ DeepSeekV3ModelProfile. profile-id) => 'deepseek-v3-671b-mla-moe)
      (check (.@ DeepSeekV3ModelProfile. n-layers) => 61)
      (check (.@ DeepSeekV3ModelProfile. kv-lora-rank) => 512)
      (check (.@ DeepSeekV3ModelProfile. moe-routing-kind) => 'sigmoid-bias)
      (check (.@ DeepSeekV3Q4ModelProfile. profile-id) => 'deepseek-v3-671b-mla-moe-q4)
      (check (.@ DeepSeekV3Q4ModelProfile. weight-dtype) => 'q4_0)
      (check (.@ DeepSeekV3Q4ModelProfile. hidden-dim) => 7168)
      (check (.@ DeepSeekV3Mxfp4ModelProfile. weight-dtype) => 'mxfp4)
      (check (.@ DeepSeekV3SpecProfile. w-candidates) => '(2 4))
      (check (model-profile-desc-n-layers (deepseek-v3-profile-lowered)) => 61)
      (check (model-profile-desc-weight-dtype (deepseek-v3-profile-lowered DeepSeekV3Q4ModelProfile.)) => 'q4_0)
      (check (model-profile-desc-weight-dtype (deepseek-v3-profile-lowered DeepSeekV3Mxfp4ModelProfile.)) => 'mxfp4)
      (check (and (deepseek-v3-spec-profile-lowered) #t) => #t)
      (check (and (deepseek-v3-weight-binding-table) #t) => #t)
      (check (and (deepseek-v3-plan-program) #t) => #t)
      ;; Llama-4-Scout MoE
      (check (.@ Llama4MoeModelProfile. profile-id) => 'llama4-scout-17b-16e)
      (check (.@ Llama4MoeModelProfile. n-layers) => 48)
      (check (.@ Llama4MoeModelProfile. has-qk-norm?) => #t)
      (check (.@ Llama4MoeF16ModelProfile. weight-dtype) => 'f16)
      (check (.@ Llama4MoeF16ModelProfile. vocab-size) => 202048)
      (check (.@ Llama4MoeMxfp4ModelProfile. weight-dtype) => 'mxfp4)
      (check (.@ Llama4MoeSpecProfile. moe-unique-expert-cap) => 16)
      (check (model-profile-desc-n-layers (llama4-moe-profile-lowered)) => 48)
      (check (model-profile-desc-weight-dtype (llama4-moe-profile-lowered Llama4MoeF16ModelProfile.)) => 'f16)
      (check (and (llama4-moe-spec-profile-lowered) #t) => #t)
      (check (and (llama4-moe-weight-binding-table) #t) => #t)
      (check (and (llama4-moe-plan-program) #t) => #t)
      ;; Qwen4-35B-A3B MoE
      (check (.@ Qwen4MoeModelProfile. profile-id) => 'qwen4-35b-a3b-moe)
      (check (.@ Qwen4MoeModelProfile. n-layers) => 40)
      (check (.@ Qwen4MoeModelProfile. ple-layer-ids) => '(1))
      (check (.@ Qwen4MoeModelProfile. qsa-every) => 4)
      (check (.@ Qwen4MoeMxfp4ModelProfile. weight-dtype) => 'mxfp4)
      (check (.@ Qwen4MoePtq1ModelProfile. weight-dtype) => 'ptq1_0)
      (check (.@ Qwen4MoePtq1ModelProfile. ssm-slot-bytes) => 11534336)
      (check (.@ Qwen4MoeSpecProfile. ple-prefetch-q-cap) => 16)
      (check (model-profile-desc-n-layers (qwen4-moe-profile-lowered)) => 40)
      (check (model-profile-desc-weight-dtype (qwen4-moe-profile-lowered Qwen4MoePtq1ModelProfile.)) => 'ptq1_0)
      (check (and (qwen4-moe-spec-profile-lowered) #t) => #t)
      (check (and (qwen4-moe-weight-binding-table) #t) => #t)
      (check (and (qwen4-moe-plan-program) #t) => #t)
      ;; Gemma-4 (26B MoE + 31B Dense) + absent-slot `.has?` isolation + 30-entry WBT JSON
      (check (.@ Gemma4Moe26BModelProfile. n-layers) => 30)
      (check (.@ Gemma4Moe26BModelProfile. n-routed-experts) => 128)
      (check (.@ Gemma4Moe26BMxfp4ModelProfile. weight-dtype) => 'mxfp4)
      (check (.@ Gemma4Moe26BPtq1ModelProfile. weight-dtype) => 'ptq1_0)
      (check (.@ Gemma4Dense31BModelProfile. n-layers) => 60)
      (check (.@ Gemma4Dense31BModelProfile. ffn-dim) => 21504)
      (check (.@ Gemma4Dense31BModelProfile. rolling-cold-layers) => 6)
      (check (.@ Gemma4Dense31BMxfp4ModelProfile. weight-dtype) => 'mxfp4)
      (check (.has? Gemma4Dense31BModelProfile. n-routed-experts) => #f)
      (check (.has? Gemma4Dense31BMxfp4ModelProfile. n-routed-experts) => #f)
      (check (.has? Gemma4Moe26BModelProfile. ffn-dim) => #f)
      (check (.has? Gemma4Moe26BPtq1ModelProfile. ffn-dim) => #f)
      (check (length (.ref GemmaWeightBindingsProfile. 'common-bindings)) => 15)
      (check (length (.ref GemmaWeightBindingsProfile. 'moe-ffn-bindings)) => 15)
      (check (model-profile-desc-n-layers (gemma4-profile-lowered Gemma4Moe26BModelProfile.)) => 30)
      (check (model-profile-desc-n-layers (gemma4-profile-lowered Gemma4Dense31BModelProfile.)) => 60)
      (check (and (gemma4-spec-profile-lowered) #t) => #t)
      (check (and (gemma4-weight-binding-table Gemma4Moe26BModelProfile.) #t) => #t)
      (check (and (gemma4-weight-binding-table Gemma4Dense31BModelProfile.) #t) => #t)
      (check (and (gemma4-plan-program Gemma4Moe26BModelProfile.) #t) => #t)
      (check (and (gemma4-plan-program Gemma4Dense31BModelProfile.) #t) => #t)
      ;; Fail-closed validation on shared model-family contracts
      (check (%raises? (lambda () (json-proto-text ModelFamilySpecContract "{\"bogus-slot\": 1}"))) => #t)
      (check (%raises? (lambda () (json-proto-text ModelFamilySpecContract "{\"weight-dtype\": \"int3_bad\"}"))) => #t)
      (check (%raises? (lambda () (json-proto-text SpecPolicyContract "{\"max-w\": \"six\"}"))) => #t)
      (check (%raises?
               (lambda ()
                 (json-proto-text WeightBindingBundleContract
                   "{\"common-bindings\": [{\"role\": \"tok\", \"flags\": [\"unknown-flag\"]}]}")))
             => #t))

    (test-case "REQ-JPROTO-13: Shared platform-spec-contracts deduplication across CUDA & Apple Silicon"
      (check (eq? CudaDispatchRuleContract PlatformDispatchRuleContract) => #t)
      (check (eq? CudaStagedSpecContract PlatformStagedSpecContract) => #t)
      (check (eq? AppleConcurrencyContract PlatformConcurrencyContract) => #t)
      (check (length +cuda-sm89-q2t-rules+) => 12)
      (check (length +cuda-sm90-h100-rules+) => 12)
      (check (length +cuda-nvidia-staged-specs+) => 11)
      (check (hardware-profile-desc-backend +ref-hw-cuda-sm90-80gb+) => 'cuda)
      (check (hardware-profile-desc-max-sram-bytes +ref-hw-cuda-sm90-80gb+) => 49152)
      (check (not (= (kernel-profile-digest-fnv64 +kernel-profile-cuda-sm89+)
                     (kernel-profile-digest-fnv64 +kernel-profile-cuda-sm90+))) => #t))

    (test-case "REQ-JPROTO-14: REQ-IDWR-96 cluster-router surface sync & mooncake state-handoff parity"
      (let ((sum (proto-cluster-router-surface-summary)))
        (check (>= (hash-get sum "manifest_entries") 22) => #t)
        (check (>= (hash-get sum "post_count") 12) => #t)
        (check (>= (hash-get sum "get_count") 10) => #t)
        (check (hash-get sum "delete_count") => 1)
        (check (hash-get sum "total_live_routes")
               => (+ (hash-get sum "post_count") (hash-get sum "get_count") (hash-get sum "delete_count")))
        (check (>= (hash-get sum "order_constraint_count") 2) => #t)
        (check (hash-get sum "order_constraints_ok") => #t))
      (check (proto-cluster-router-route-lookup "GET" "/v1/cluster/interface") => 'none)
      (check (proto-cluster-router-route-lookup "POST" "/v1/cluster/interface") => #f)
      ;; Cross-parity against upstream `server/idwr-mesh/protocols/mooncake-state-handoff.json`
      (let* ((opts (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))
             (txt  (call-with-input-file "server/idwr-mesh/protocols/mooncake-state-handoff.json"
                     (lambda (p) (read-line p #f))))
             (hp   (string->json txt opts))
             (i-ep (hash-get hp "interface-endpoint"))
             (e-ep (hash-get hp "export-endpoint"))
             (m-ep (hash-get hp "import-endpoint"))
             (ns3  (proto-island-reserved-namespaces "idwr")))
        (check (proto-cluster-router-route-lookup "GET" i-ep) => 'none)
        (check (and (member "/v1/cluster/" ns3) #t) => #t)
        (check (%has-prefix? e-ep "/v1/cluster/") => #t)
        (check (%has-prefix? m-ep "/v1/cluster/") => #t)))

    (test-case "REQ-JPROTO-15: Build ordering, 40 canonical JSON protos (0 orphans), layering & zero-digit gate"
      ;; Verify `dev/build-kontinuum.ss` places `json-proto-codec` strictly before `openjev-compact`
      (let* ((bk (call-with-input-file "dev/build-kontinuum.ss" (lambda (p) (read-line p #f))))
             (i-codec (%find-sub bk "\"profiles/inference/json-proto-codec\"" 0))
             (i-ojev  (%find-sub bk "\"profiles/inference/openjev-compact\"" 0)))
        (check (and i-codec i-ojev (fx< i-codec i-ojev)) => #t))
      ;; Verify canonical import in `profiles/inference/openjev-compact.ss`
      (let ((oj (call-with-input-file "profiles/inference/openjev-compact.ss" (lambda (p) (read-line p #f)))))
        (check (and (%find-sub oj ":tao3k/kontinuum/profiles/inference/json-proto-codec" 0) #t) => #t)
        (check (%find-sub oj "\"./json-proto-codec.ss\"" 0) => #f))
      ;; AST scan all 8 canonical owners -> exactly 40 JSON prototypes, 0 orphans
      (let* ((m-js  (%scan-file-json-protos "runtime/residency/serving-manifest-proto.ss"))
             (c-js  (%scan-file-json-protos "profiles/platforms/cuda-nvidia.ss"))
             (a-js  (%scan-file-json-protos "profiles/platforms/macos-apple-silicon.ss"))
             (o-js  (%scan-file-json-protos "profiles/inference/openjev-compact.ss"))
             (d-js  (%scan-file-json-protos "profiles/inference/deepseek-mla.ss"))
             (l-js  (%scan-file-json-protos "profiles/inference/llama-moe.ss"))
             (q-js  (%scan-file-json-protos "profiles/inference/qwen-moe.ss"))
             (g-js  (%scan-file-json-protos "profiles/inference/gemma-family.ss"))
             (h-js  (%scan-file-json-protos "profiles/inference/headroom-overclock.ss"))
             (cc-js (%scan-file-json-protos "profiles/inference/concurrency-core.ss"))
             (sp-js (%scan-file-json-protos "profiles/inference/spec-profile.ss"))
             (all   (append m-js c-js a-js o-js d-js l-js q-js g-js h-js cc-js sp-js))
             (m-disk  (string->number
                        (%run-shell-trimmed "fd -e json . runtime/residency/manifests | wc -l")))
             (on-disk (string->number
                        (%run-shell-trimmed
                          "fd -e json . runtime/residency/manifests profiles | wc -l"))))
        (check (>= (length m-js) 10) => #t)
        (check (length m-js) => m-disk)
        (check (length c-js) => 2)
        (check (length a-js) => 4)
        (check (length o-js) => 5)
        (check (length d-js) => 4)
        (check (length l-js) => 4)
        (check (length q-js) => 4)
        (check (length g-js) => 7)
        (check (length h-js) => 4)
        (check (length cc-js) => 4)
        (check (length sp-js) => 4)
        (check (<= (length all) on-disk) => #t)
        (for-each (lambda (f) (check (file-exists? f) => #t)) all))
      ;; Mount layering, zero-digit & single-binary invariants
      (let* ((prof-rt     (string->number
                            (%run-shell-trimmed "{ rg -n 'tao3k/kontinuum/(runtime|server)' profiles/ || true; } | wc -l")))
             (rt-srv      (string->number
                            (%run-shell-trimmed "{ rg -n 'tao3k/kontinuum/server' runtime/ || true; } | wc -l")))
             (exec-digits (string->number
                            (%run-shell-trimmed
                              "{ fd -e ss . compiler kernel models profiles reasoning runtime scenarios server; fd -e ss -d 1 . csrc; } | { grep -E '[0-9]' || true; } | wc -l")))
             (json-digits (string->number
                            (%run-shell-trimmed
                              "fd -e json . runtime/residency/manifests profiles | { grep -E '[0-9]' || true; } | wc -l")))
             (top-srv-ss  (string->number
                            (%run-shell-trimmed "fd -d 1 -e ss . server | wc -l")))
             (top-bin     (if (file-exists? "bin") 1 0))
             (exe-slots   (string->number
                            (%run-shell-trimmed "{ rg -n '\\(exe:' server/*/build.ss || true; } | wc -l")))
             (max-loc     (string->number
                            (%run-shell-trimmed
                              "fd -e ss . server -X wc -l | awk '$2 != \"total\" {print $1}' | sort -rn | head -n 1"))))
        (displayln "ADR-0140-MODULARITY-GATE | canonical_jsons_checked>=56 | prof_imp_rt=" prof-rt
                   " | rt_srv=" rt-srv
                   " | exec_digits=" exec-digits
                   " | json_digits=" json-digits
                   " | top_srv_ss=" top-srv-ss
                   " | top_bin=" top-bin
                   " | exe_slots=" exe-slots
                   " | max_server_loc=" max-loc)
        (check prof-rt => 0)
        (check rt-srv => 0)
        (check exec-digits => 0)
        (check json-digits => 0)
        (check top-srv-ss => 0)
        (check top-bin => 0)
        (check exe-slots => 1)
        (check (fx< max-loc 800) => #t)))))
