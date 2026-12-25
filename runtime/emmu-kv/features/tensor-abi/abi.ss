;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Runtime EMMU-KV Tensor ABI & Platform Hardware Catalog (`runtime/emmu-kv/features/tensor-abi/abi.ss`):
;;;   1. AOT Scheme Safetensors JSON Header Parser & OpenJev-4B Zero-String C-ABI Loader
;;;      (eliminates hand-rolled C `strstr`/`strchr`/`snprintf` in `idwr_openjev_head.c`).
;;;   2. AOT Scheme HuggingFace `qwen4_moe` `config.json` POO Contract Parser -> Pure Wire ABI
;;;      (replaces 122-line C JSON parser in `prim_graph_exec.c`).
;;;   3. Declarative POO Hardware Platform Catalog (`protocols/platform-hardware-catalog.json`)
;;;      (replaces static C string catalog & `str_eq_ci` in `platform_catalog.c`/`registry.c`).

(import :std/interface
        :std/sync/atomic
        "types.ss"
         :std/encoding/json
        :std/vector/u8vector
        (only-in :clan/poo/object .o .ref .slot? .+)
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-file-info-size host-storage-file-info host-storage-open-input-file)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability host-port-close-input! host-port-read-subu8vector!))

(export (import: "types.ss")
        make-tensor-abi-iface
         OpenJevHeadContract
        QwenModelConfigContract
        PlatformBackendEntryContract
        PlatformHardwareCatalogContract
        +openjev-tensor-specs+
        +platform-hardware-catalog+
        tensor-abi-fault-count
        reset-tensor-abi-fault-count!
        safetensors-read-header
        openjev-head-extract-spans
        openjev-head-verify-f32-spans
        qwen-config-parse->wire
        qwen-config-validate-via-wire
        platform-catalog-find
        platform-backend-id-from-name
        platform-backend-vendor
        platform-backend-runtime-api
        platform-backend-device-class
        platform-backend-os-mask)

(def %st-json-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

;; ============================================================================
;; 1. OpenJev-4B Safetensors JSON Parser -> Pure-Numeric Wire ABI
;; ============================================================================

(def OpenJevHeadContract
  (Record
    input-dim:    [Integer default: 2560]
    set-dim:      [Integer default: 512]
    set-layers:   [Integer default: 2]
    set-heads:    [Integer default: 8]
    ffn-dim:      [Integer default: 2048]
    tensor-count: [Integer default: 30]))

;; Exact canonical 30-tensor table matching `kont_idwr_scheme_abi_gen.h` (`0..29`).
;; Each entry: `(slot-idx tensor-name expected-elems)`.
(def +openjev-tensor-specs+
  (let* ((H 2560) (D 512) (F 2048)
         (base
           (list (list 0 "question_projection.weight"    (* D H))
                 (list 1 "question_projection.bias"      D)
                 (list 2 "option_projection.weight"      (* D H))
                 (list 3 "option_projection.bias"        D)
                 (list 4 "question_compatibility.weight" (* D D))
                 (list 5 "option_compatibility.weight"   (* D D))))
         (block-templates
           (list (cons "attention_norm.weight"    D)
                 (cons "attention_norm.bias"      D)
                 (cons "attention.in_proj_weight" (* 3 D D))
                 (cons "attention.in_proj_bias"   (* 3 D))
                 (cons "attention.out_proj.weight" (* D D))
                 (cons "attention.out_proj.bias"   D)
                 (cons "ffn_norm.weight"          D)
                 (cons "ffn_norm.bias"            D)
                 (cons "ffn.0.weight"             (* F D))
                 (cons "ffn.0.bias"               F)
                 (cons "ffn.2.weight"             (* D F))
                 (cons "ffn.2.bias"               D))))
    (let lp ((l 0) (acc (reverse base)))
      (if (= l 2)
        (reverse acc)
        (let ((pfx (string-append "interactor.blocks." (number->string l) "."))
              (slot-base (+ 6 (* l 12))))
          (let blp ((xs block-templates) (k 0) (a acc))
            (if (null? xs)
              (lp (+ l 1) a)
              (blp (cdr xs) (+ k 1)
                   (cons (list (+ slot-base k)
                               (string-append pfx (caar xs))
                               (cdar xs))
                         a)))))))))

;; Read `.safetensors` 8-byte LE header length + UTF-8 JSON object in one pass.
;; Returns `(values data-base-off header-hash)`.
(def (safetensors-read-header (path : :string))
  (let* ((p (host-storage-open-input-file (list path: path)))
         (len-buf (make-u8vector 8 0)))
    (try
      (let ((n0 (host-port-read-subu8vector! len-buf 0 8 p)))
        (unless (= n0 8)
          (error "safetensors: truncated header length" path))
        (let* ((hdr-len (u8vector-u64-native-ref len-buf 0)))
          (when (or (<= hdr-len 0) (> hdr-len (* 64 1024 1024)))
            (error "safetensors: invalid header length" path hdr-len))
          (let* ((hdr-bytes (make-u8vector hdr-len 0))
                 (n1 (host-port-read-subu8vector! hdr-bytes 0 hdr-len p)))
            (unless (= n1 hdr-len)
              (error "safetensors: truncated JSON header" path hdr-len n1))
            (let* ((txt (bytes->string hdr-bytes))
                   (ht  (string->json txt %st-json-opts)))
              (unless (hash-table? ht)
                (error "safetensors: header is not JSON object" path))
              (values (+ 8 hdr-len) ht)))))
      (finally (host-port-close-input! p)))))

;; Validate and pack all 30 OpenJev-4B F32 tensor spans into `(values data-base-off u64vector-60)`.
(def (openjev-head-extract-spans (path : :string))
  (let-values (((data-base hdr) (safetensors-read-header path)))
    (let ((spans (make-u64vector 60 0)))
      (for-each
        (lambda (spec)
          (let* ((slot  (car spec))
                 (name  (cadr spec))
                 (elems (caddr spec))
                 (entry (hash-ref hdr name #f)))
            (unless (hash-table? entry)
              (error "openjev-head: missing tensor in safetensors header" name))
            (let ((dt   (hash-ref entry "dtype" ""))
                  (offs (hash-ref entry "data_offsets" #f)))
              (unless (and (string? dt) (string=? dt "F32"))
                (error "openjev-head: expected F32 tensor dtype" name dt))
              (unless (and (list? offs) (= (length offs) 2)
                           (integer? (car offs)) (integer? (cadr offs)))
                (error "openjev-head: invalid data_offsets" name offs))
              (let* ((o0 (car offs))
                     (o1 (cadr offs))
                     (blen (- o1 o0))
                     (want (* elems 4)))
                (unless (and (>= o0 0) (= blen want))
                  (error "openjev-head: byte length mismatch" name blen want))
                (u64vector-set! spans (* slot 2) o0)
                (u64vector-set! spans (+ (* slot 2) 1) blen)))))
        +openjev-tensor-specs+)
      (values data-base spans))))

;; Pure-Scheme F32 Safetensors span verification with zero native C parser FFI.
;; Verifies exact file bounds and reads finite F32 probes via `:std/vector/u8vector`.
(def (openjev-head-verify-f32-spans (path : :string))
  (let-values (((data-base spans) (openjev-head-extract-spans path)))
    (let* ((fsz (host-file-info-size (host-storage-file-info path)))
           (tmp (make-u8vector 16 0))
           (p   (host-storage-open-input-file (list path: path)))
           (sum 0.0))
      (try
        (let lp ((s 0))
          (when (< s 30)
            (let* ((off (+ data-base (u64vector-ref spans (* s 2))))
                   (len (u64vector-ref spans (+ (* s 2) 1))))
              (unless (and (>= len 16) (<= (+ off len) fsz))
                (error "openjev-head: tensor span out of bounds" s off len fsz))
              (input-port-byte-position p off)
              (host-port-read-subu8vector! tmp 0 16 p)
              (let ((v (u8vector-float-native-ref tmp 0)))
                (unless (finite? v) (error "openjev-head: non-finite F32 weight" s v))
                (set! sum (+ sum v))))
            (lp (+ s 1))))
        (finally (host-port-close-input! p)))
      (values data-base spans sum))))

;; ============================================================================
;; 2. HuggingFace `qwen4_moe` `config.json` POO Contract -> Pure Wire ABI
;; ============================================================================

(def QwenModelConfigContract
  (Record
    num-hidden-layers:               [Integer default: 40]
    hidden-size:                     [Integer default: 2048]
    hc-count:                        [Integer default: 4]
    hc-lowrank:                      [Integer default: 128]
    ple-layer-id:                    [Integer default: -1]
    ple-head-dim:                    [Integer default: 128]
    ple-seed:                        [Integer default: 1234]
    num-attention-heads:             [Integer default: 16]
    num-key-value-heads:             [Integer default: 4]
    head-dim:                        [Integer default: 128]
    rotary-dim:                      [Integer default: 128]
    indexer-compress-ratio:          [Integer default: 4]
    indexer-n-heads:                 [Integer default: 4]
    indexer-head-dim:                [Integer default: 128]
    indexer-budget:                  [Integer default: 2048]
    qsa-sink:                        [Integer default: 0]
    qsa-local:                       [Integer default: 0]
    linear-num-key-heads:            [Integer default: 16]
    linear-num-value-heads:          [Integer default: 32]
    linear-key-head-dim:             [Integer default: 128]
    linear-conv-kernel-dim:          [Integer default: 4]
    num-experts:                     [Integer default: 256]
    num-experts-per-tok:             [Integer default: 8]
    moe-intermediate-size:           [Integer default: 512]
    shared-expert-intermediate-size: [Integer default: 512]
    vocab-size:                      [Integer default: 248320]
    eos-token-id:                    [Integer default: 151645]
    rms-norm-eps:                    [Real    default: 1e-6]
    rope-theta:                      [Real    default: 1e7]))

(def (%ht-u32 (ht : :t) (k : :string) (req? : :boolean) (defv : :integer))
  (let ((v (hash-ref ht k 'missing)))
    (cond
     ((eq? v 'missing)
      (if req? (error "qwen-config: missing required integer key" k) defv))
     ((and (integer? v) (exact? v) (>= v 0) (<= v #xffffffff)) v)
     (else (error "qwen-config: invalid u32 value" k v)))))

(def (%ht-num (ht : :t) (k : :string) (defv : :real))
  (let ((v (hash-ref ht k 'missing)))
    (cond
     ((eq? v 'missing) defv)
     ((and (real? v) (finite? v)) (exact->inexact v))
     (else (error "qwen-config: invalid finite real value" k v)))))

;; Parse official HuggingFace `qwen4_moe` `config.json` in Gerbil Scheme via `:std/encoding/json`
;; and emit pure numeric wire tuple `(values u32vec-25 eos-id ple-seed rms-eps rope-theta layer-u8 n-layers)`.
(def (qwen-config-parse->wire (json-text : :string))
  (let ((root (string->json json-text %st-json-opts)))
    (unless (hash-table? root)
      (error "qwen-config: root must be JSON object"))
    (let ((mt (hash-ref root "model_type" "")))
      (unless (and (string? mt) (string=? mt "qwen4_moe"))
        (error "qwen-config: model_type must be qwen4_moe" mt)))
    (let* ((tc-raw (hash-ref root "text_config" #f))
           (ts (if tc-raw
                 (begin
                   (unless (hash-table? tc-raw)
                     (error "qwen-config: text_config must be JSON object"))
                   (let ((tmt (hash-ref tc-raw "model_type" #f)))
                     (when (and tmt (not (or (equal? tmt "qwen4_moe_text")
                                             (equal? tmt "qwen4_moe"))))
                       (error "qwen-config: invalid text_config.model_type" tmt)))
                   tc-raw)
                 root))
           (n-layers   (%ht-u32 ts "num_hidden_layers" #t 0))
           (hidden     (%ht-u32 ts "hidden_size" #t 0))
           (hc-count   (%ht-u32 ts "hc_count" #f 4))
           (hc-lr      (%ht-u32 ts "hc_lowrank" #t 0))
           (n-q        (%ht-u32 ts "num_attention_heads" #t 0))
           (n-kvh      (%ht-u32 ts "num_key_value_heads" #t 0))
           (head-dim   (%ht-u32 ts "head_dim" #t 0))
           (gdn-k      (%ht-u32 ts "linear_num_key_heads" #t 0))
           (gdn-v      (%ht-u32 ts "linear_num_value_heads" #t 0))
           (gdn-hd     (%ht-u32 ts "linear_key_head_dim" #t 0))
           (gdn-vhd    (%ht-u32 ts "linear_value_head_dim" #f gdn-hd))
           (gdn-conv   (%ht-u32 ts "linear_conv_kernel_dim" #f 4))
           (n-exp      (%ht-u32 ts "num_experts" #t 0))
           (topk       (%ht-u32 ts "num_experts_per_tok" #t 0))
           (moe-ffn    (%ht-u32 ts "moe_intermediate_size" #t 0))
           (sh-ffn     (%ht-u32 ts "shared_expert_intermediate_size" #t 0))
           (vocab      (%ht-u32 ts "vocab_size" #t 0))
           (qsa-ratio  (%ht-u32 ts "indexer_compress_ratio" #f 4))
           (qsa-ih     (%ht-u32 ts "indexer_n_heads" #f 4))
           (qsa-id     (%ht-u32 ts "indexer_head_dim" #f 128))
           (qsa-bgt    (%ht-u32 ts "indexer_budget" #f 2048))
           (qsa-sink   (%ht-u32 ts "qsa_sink" #f 0))
           (qsa-local  (%ht-u32 ts "qsa_local" #f 0))
           (rp-raw     (hash-ref ts "rope_parameters" #f))
           (rp         (and (hash-table? rp-raw) rp-raw))
           (prf        (if (hash-key? ts "partial_rotary_factor")
                         (%ht-num ts "partial_rotary_factor" 1.0)
                         (if rp (%ht-num rp "partial_rotary_factor" 1.0) 1.0)))
           (rope-theta (if (hash-key? ts "rope_theta")
                         (%ht-num ts "rope_theta" 1e7)
                         (if rp (%ht-num rp "rope_theta" 1e7) 1e7)))
           (rms-eps    (%ht-num ts "rms_norm_eps" 1e-6))
           (rot-dim    (%ht-u32 ts "rotary_dim" #f (inexact->exact (round (* prf head-dim)))))
           (eos-raw    (hash-ref ts "eos_token_id" 151645))
           (eos-id     (if (and (integer? eos-raw) (exact? eos-raw)) eos-raw 151645))
           (seed-raw   (hash-ref ts "seed" 1234))
           (ple-seed   (if (and (integer? seed-raw) (exact? seed-raw) (>= seed-raw 0)) seed-raw 1234))
           (ple-hd0    (if (hash-key? ts "ple_embed_dim")
                         (let ((pe (%ht-u32 ts "ple_embed_dim" #t 0)))
                           (when (or (= pe 0) (not (= (modulo pe 16) 0)))
                             (error "qwen-config: invalid ple_embed_dim" pe))
                           (quotient pe 16))
                         128))
           (ple-hd     (%ht-u32 ts "ple_head_dim" #f ple-hd0))
           (ple-id     (let ((pids (hash-ref ts "ple_layer_ids" 'missing)))
                         (cond
                          ((eq? pids 'missing) -1)
                          ((not (list? pids)) (error "qwen-config: ple_layer_ids must be list"))
                          ((null? pids) -1)
                          (else
                           (let ((v (car pids)))
                             (unless (and (integer? v) (exact? v) (>= v 1) (<= v n-layers))
                               (error "qwen-config: ple_layer_ids out of bounds" v))
                             (- v 1)))))))
      (unless (= gdn-vhd gdn-hd)
        (error "qwen-config: linear_value_head_dim mismatch" gdn-vhd gdn-hd))
      (when (or (< n-layers 1) (> n-layers 64))
        (error "qwen-config: num_hidden_layers out of bounds" n-layers))
      (let ((lmask (make-u8vector n-layers 0))
            (ltypes (hash-ref ts "layer_types" 'missing)))
        (if (not (eq? ltypes 'missing))
          (begin
            (unless (and (list? ltypes) (= (length ltypes) n-layers))
              (error "qwen-config: layer_types length mismatch" n-layers))
            (let lp ((xs ltypes) (i 0))
              (unless (null? xs)
                (cond
                 ((equal? (car xs) "full_attention")   (u8vector-set! lmask i 1))
                 ((equal? (car xs) "linear_attention") (u8vector-set! lmask i 0))
                 (else (error "qwen-config: unknown layer_type" (car xs))))
                (lp (cdr xs) (+ i 1)))))
          (let ((fi (%ht-u32 ts "full_attention_interval" #f 4)))
            (when (= fi 0) (error "qwen-config: full_attention_interval must be > 0"))
            (let lp ((i 0))
              (when (< i n-layers)
                (u8vector-set! lmask i (if (= (modulo (+ i 1) fi) 0) 1 0))
                (lp (+ i 1))))))
        (let ((w (make-u32vector 25 0)))
          (u32vector-set! w 0 n-layers)   (u32vector-set! w 1 hidden)
          (u32vector-set! w 2 hc-count)   (u32vector-set! w 3 hc-lr)
          (u32vector-set! w 4 (bitwise-and ple-id #xffffffff))
          (u32vector-set! w 5 ple-hd)     (u32vector-set! w 6 n-q)
          (u32vector-set! w 7 n-kvh)      (u32vector-set! w 8 head-dim)
          (u32vector-set! w 9 rot-dim)    (u32vector-set! w 10 qsa-ratio)
          (u32vector-set! w 11 qsa-ih)    (u32vector-set! w 12 qsa-id)
          (u32vector-set! w 13 qsa-bgt)   (u32vector-set! w 14 qsa-sink)
          (u32vector-set! w 15 qsa-local) (u32vector-set! w 16 gdn-k)
          (u32vector-set! w 17 gdn-v)     (u32vector-set! w 18 gdn-hd)
          (u32vector-set! w 19 gdn-conv)  (u32vector-set! w 20 n-exp)
          (u32vector-set! w 21 topk)      (u32vector-set! w 22 moe-ffn)
          (u32vector-set! w 23 sh-ffn)    (u32vector-set! w 24 vocab)
          (values w eos-id ple-seed rms-eps rope-theta lmask n-layers))))))

;; Parse and validate Qwen4 config natively in Pure Scheme (ZERO C config-wire FFI!).
;; Returns `(values ok? out-u32-6)` with `{n_layers, hidden_dim, rot_dim, ple_id, qsa_cnt, vocab}`.
(def *tensor-abi-fault-count* (make-atomic-fxbox 0))
(def (tensor-abi-fault-count) => :fixnum (atomic-fxbox-ref *tensor-abi-fault-count* (memory-order acquire)))
(def (reset-tensor-abi-fault-count!) (atomic-fxbox-set! *tensor-abi-fault-count* 0 (memory-order release)) (void))
(def (%tensor-abi-record-fault! _e) (atomic-fxbox-fetch-add! *tensor-abi-fault-count* 1 (memory-order relaxed)) (void))

(def (qwen-config-validate-via-wire (json-text : :string))
  (let ((out6 (make-u32vector 6 0)))
    (try
      (let-values (((w eos seed eps theta lmask n-layers) (qwen-config-parse->wire json-text)))
        (let ((hidden   (u32vector-ref w 1))
              (hc-count (u32vector-ref w 2))
              (ple-id   (u32vector-ref w 4))
              (rot-dim  (u32vector-ref w 9))
              (vocab    (u32vector-ref w 24)))
          (if (and (> n-layers 0) (<= n-layers 256) (> hidden 0) (> vocab 0)
                   (or (= hc-count 0) (and (>= hc-count 1) (<= hc-count 8)))
                   (> eps 0.0) (> theta 0.0))
            (let ((qcnt (let lp ((i 0) (acc 0))
                          (if (= i n-layers)
                            acc
                            (lp (+ i 1) (+ acc (if (= (u8vector-ref lmask i) 1) 1 0)))))))
              (u32vector-set! out6 0 n-layers)
              (u32vector-set! out6 1 hidden)
              (u32vector-set! out6 2 rot-dim)
              (u32vector-set! out6 3 ple-id)
              (u32vector-set! out6 4 qcnt)
              (u32vector-set! out6 5 vocab)
              (values #t out6))
            (values #f out6))))
      (catch (_e)
        (%tensor-abi-record-fault! _e)
        (values #f out6)))))

;; ============================================================================
;; 3. Declarative POO Hardware Platform Catalog (replaces `platform_catalog.c`)
;; ============================================================================

(def PlatformBackendEntryContract
  (Record
    id:            [Integer default: 0]
    name:          [String  default: "cpu"]
    aliases:       [(List String) default: '("cpu")]
    vendor:        [String  default: "Portable"]
    runtime_api:   [String  default: "C11/SIMD/POSIX"]
    device_class:  [Integer default: 0]
    os_mask:       [Integer default: 3]
    supports_vmm:  [Bool    default: #f]
    supports_0ulp: [Bool    default: #t]))

(def PlatformHardwareCatalogContract
  (Record
    schema_version:  [Integer default: 1]
    default_backend: [String  default: "cpu"]
    backends:        [(List PlatformBackendEntryContract) default: '()]))

(def +platform-hardware-catalog+
  (.+ (record-defaults PlatformHardwareCatalogContract)
      (json-proto PlatformHardwareCatalogContract "./protocols/platform-hardware-catalog.json")))

(def (%ascii-downcase (s : :string))
  (let* ((n (string-length s))
         (out (make-string n)))
    (let lp ((i 0))
      (if (= i n)
        out
        (let ((c (string-ref s i)))
          (string-set! out i (if (and (char>=? c #\A) (char<=? c #\Z))
                               (integer->char (+ (char->integer c) 32))
                               c))
          (lp (+ i 1)))))))

(def +platform-alias-table+
  (let ((ht (make-hash-table)))
    (for-each
      (lambda (entry)
        (hash-put! ht (%ascii-downcase (.ref entry 'name)) entry)
        (for-each (lambda (al) (hash-put! ht (%ascii-downcase al) entry))
                  (.ref entry 'aliases)))
      (.ref +platform-hardware-catalog+ 'backends))
    ht))

(def (platform-catalog-find (name : :string))
  (let ((k (%ascii-downcase name)))
    (if (or (= (string-length k) 0) (string=? k "auto"))
      (hash-ref +platform-alias-table+ (.ref +platform-hardware-catalog+ 'default_backend) #f)
      (hash-ref +platform-alias-table+ k #f))))

(def (platform-backend-id-from-name (name : :string))
  (let ((k (%ascii-downcase name)))
    (if (or (= (string-length k) 0) (string=? k "auto"))
      -1
      (let ((e (hash-ref +platform-alias-table+ k #f)))
        (if e (.ref e 'id) -2)))))

(def (platform-backend-vendor (name : :string))
  (let ((e (platform-catalog-find name))) (if e (.ref e 'vendor) "unknown")))

(def (platform-backend-runtime-api (name : :string))
  (let ((e (platform-catalog-find name))) (if e (.ref e 'runtime_api) "unknown")))

(def (platform-backend-device-class (name : :string))
  (let ((e (platform-catalog-find name))) (if e (.ref e 'device_class) -1)))

(def (platform-backend-os-mask (name : :string))
  (let ((e (platform-catalog-find name))) (if e (.ref e 'os_mask) 0)))

(defstruct tensor-abi-adapter () final: #t)

(defmethod {safetensors-read-header tensor-abi-adapter}
  (lambda (_self path) (safetensors-read-header path)))

(defmethod {openjev-extract-spans tensor-abi-adapter}
  (lambda (_self path) (openjev-head-extract-spans path)))

(defmethod {openjev-verify-f32-spans tensor-abi-adapter}
  (lambda (_self path) (openjev-head-verify-f32-spans path)))

(defmethod {qwen-config-parse->wire tensor-abi-adapter}
  (lambda (_self json-text) (qwen-config-parse->wire json-text)))

(defmethod {qwen-config-validate-via-wire tensor-abi-adapter}
  (lambda (_self json-text) (qwen-config-validate-via-wire json-text)))

(defmethod {platform-catalog-find tensor-abi-adapter}
  (lambda (_self name) (platform-catalog-find name)))

(defmethod {platform-backend-id-from-name tensor-abi-adapter}
  (lambda (_self name) (platform-backend-id-from-name name)))

(defmethod {platform-backend-vendor tensor-abi-adapter}
  (lambda (_self name) (platform-backend-vendor name)))

(defmethod {platform-backend-runtime-api tensor-abi-adapter}
  (lambda (_self name) (platform-backend-runtime-api name)))

(defmethod {platform-backend-device-class tensor-abi-adapter}
  (lambda (_self name) (platform-backend-device-class name)))

(defmethod {platform-backend-os-mask tensor-abi-adapter}
  (lambda (_self name) (platform-backend-os-mask name)))

(def (make-tensor-abi-iface)
  (TensorAbiIface (make-tensor-abi-adapter)))
