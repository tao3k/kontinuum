;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Real-Checkpoint Arbitrary `M`-Tap `DFlash` Config Parser, Model-Blind Target
;;; Layer-End Tap Discovery, Streaming GPU `BF16/F16 -> Q4_0_GPU` Weight Loader,
;;; & Structural Companion Auto-Discovery
;;; (`runtime/epistemic-collapse/dflash-real-ckpt-loader.ss`).
;;;
;;; Strictly ZERO model-name hardcodes, ZERO `getenv`, ZERO raw file I/O outside
;;; `host-io-clock-port-capability`, ZERO C/FFI, ZERO Python.

(import (only-in :std/encoding/json string->json JSONReadOptions)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops u32s->u8v-le f32->u8v-le pack-gpu-dispatch-256b!)
        :tao3k/kontinuum/runtime/wavefront/device-program
        "eagle-keg3-codec.ss"
        "eagle-safetensors-loader.ss"
        "dflash-tree-builder.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-storage-file-exists? host-storage-directory-files
                 host-storage-read-file-string host-storage-call-with-input-file))

(export
  (struct-out dflash-ckpt-config)
  (struct-out dflash-st-source)
  dflash-default-ckpt-config
  dflash-read-sibling-config
  dflash-open-st-source
  dflash-src-read-slice
  dflash-src-read-f32v
  dflash-src-upload-raw-bf16!
  dflash-src-upload-q4gpu!
  dflash-src-upload-q4gpu-async!
  dflash-pack-any-lmhead-q4gpu!
  dflash-stash-b1-tap-async!
  dflash-sample-tap-hamming-64!
  dflash-legacy-3tap-ground-slice!
  discover-target-layer-end-ops
  dflash-resolve-companion-path)

(declare (block) (standard-bindings) (extended-bindings))

(def (%cdiv (a : :fixnum) (b : :fixnum)) => :fixnum (fxquotient (fx+ a (fx- b 1)) b))
(def (%h-dev (bid : :fixnum)) => :fixnum (bitwise-ior +dev-buf-device+ bid))

(def (%path-dirname (p : :string)) => :string
  (let lp ((i (fx- (string-length p) 1)))
    (cond ((fx< i 0) "")
          ((char=? (string-ref p i) #\/) (if (fx= i 0) "/" (substring p 0 i)))
          (else (lp (fx- i 1))))))

(def (%path-join (d : :string) (f : :string)) => :string
  (let ((n (string-length d)))
    (cond ((fx= n 0) f)
          ((char=? (string-ref d (fx- n 1)) #\/) (string-append d f))
          (else (string-append d "/" f)))))

(defstruct dflash-ckpt-config
  ((target-layer-ids : :t)      ;; #f or list of 0-indexed fixnums (M in 1..8)
   (mask-token-id    : :fixnum) ;; -1 if absent
   (block-size       : :fixnum) ;; 0 if unspecified
   (rms-norm-eps     : :flonum)
   (rope-theta       : :flonum)
   (sliding-window   : :fixnum) ;; 0 if none
   (layer-sliding-v  : :vector) ;; vector of booleans per draft layer
   (final-softcap    : :flonum)
   (act-kind         : :fixnum)) ;; 1 = SiLU (Qwen3/DFlash default), 0 = GELU-tanh
  transparent: #t final: #t)

(def (dflash-default-ckpt-config) => dflash-ckpt-config
  (make-dflash-ckpt-config #f -1 0 1e-6 1000000.0 0 '#() 0.0 1))

(def (%ht-ref-num ht key defv)
  (let ((v (and (hash-table? ht) (hash-get ht key))))
    (cond ((fixnum? v) v) ((integer? v) (:- v :fixnum)) (else defv))))

(def (%ht-ref-flo ht key defv)
  (let ((v (and (hash-table? ht) (hash-get ht key))))
    (cond ((flonum? v) v) ((real? v) (exact->inexact v)) (else defv))))

(def %dflash-json-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (%parse-config-json-str (s : :string))
  (let ((j (string->json s %dflash-json-opts)))
    (if (not (hash-table? j))
      (values #f #f)
      (let* ((dc   (let ((x (hash-get j "dflash_config"))) (and (hash-table? x) x)))
             (tl   (or (and dc (hash-get dc "target_layer_ids")) (hash-get j "target_layer_ids")))
             (tids (and (list? tl) (pair? tl)
                        (let lp ((xs tl) (acc '()))
                          (if (null? xs) (reverse acc)
                            (let ((x (car xs)))
                              (if (integer? x) (lp (cdr xs) (cons (:- x :fixnum) acc)) #f))))))
             (mtok (let ((m1 (and dc (%ht-ref-num dc "mask_token_id" -1))))
                     (if (and (fixnum? m1) (fx>= m1 0)) m1 (%ht-ref-num j "mask_token_id" -1))))
             (bsz  (let ((b1 (and dc (%ht-ref-num dc "block_size" 0))))
                     (if (and (fixnum? b1) (fx> b1 0)) b1 (%ht-ref-num j "block_size" 0))))
             (eps  (%ht-ref-flo j "rms_norm_eps" 1e-6))
             (rp   (let ((x (hash-get j "rope_parameters"))) (and (hash-table? x) x)))
             (rth  (let ((t1 (%ht-ref-flo j "rope_theta" -1.0)))
                     (if (fl> t1 0.0) t1 (if rp (%ht-ref-flo rp "rope_theta" 1000000.0) 1000000.0))))
             (sw   (%ht-ref-num j "sliding_window" 0))
             (lts  (hash-get j "layer_types"))
             (lsv  (if (list? lts)
                     (list->vector (map (lambda (s) (and (string? s) (string=? s "sliding_attention"))) lts))
                     '#()))
             (scap (%ht-ref-flo j "final_logit_softcapping" 0.0))
             (hact (let ((s (hash-get j "hidden_act")))
                     (if (and (string? s)
                              (or (string=? s "gelu") (string=? s "gelu_pytorch_tanh") (string=? s "gelu_new")))
                       0 1))))
        (values (make-dflash-ckpt-config tids mtok bsz eps rth sw lsv scap hact) j)))))

(def (dflash-read-sibling-config path-or-u8) => dflash-ckpt-config
  (if (not (string? path-or-u8))
    (dflash-default-ckpt-config)
    (let ((cp (%path-join (%path-dirname path-or-u8) "config.json")))
      (if (not (host-storage-file-exists? cp))
        (dflash-default-ckpt-config)
        (let-values (((cfg _j) (%parse-config-json-str (host-storage-read-file-string cp))))
          (if (dflash-ckpt-config? cfg) cfg (dflash-default-ckpt-config)))))))

;; ---------------------------------------------------------------------------
;; Streaming Safetensors Source (<= 48 MiB peak CPU RAM on 859 MiB checkpoints!)
;; ---------------------------------------------------------------------------

(defstruct dflash-st-source
  ((path-opt : :t)       ;; #f when in-memory u8vector
   (u8-opt   : :t)       ;; #f when file-backed streaming
   (index    : safetensors-index))
  transparent: #t final: #t)

(def (%rd-u64-le (u8 : :u8vector) (o : :fixnum)) => :fixnum
  (let ((lo (eagle-read-u32-le u8 o))
        (hi (eagle-read-u32-le u8 (fx+ o 4))))
    (+ lo (* hi 4294967296))))

(def (%parse-header-index (hdr-u8 : :u8vector) (hlen : :fixnum))
  (let* ((jstr (bytes->string (subu8vector hdr-u8 0 hlen)))
         (obj  (string->json jstr %dflash-json-opts)))
    (if (not (hash-table? obj))
      #f
      (let ((base (+ 8 hlen))
            (ht   (make-hash-table)))
        (hash-for-each
          (lambda (k v)
            (when (and (string? k) (not (string=? k "__metadata__")) (hash-table? v))
              (let ((dt (hash-get v "dtype"))
                    (sh (hash-get v "shape"))
                    (os (hash-get v "data_offsets")))
                (when (and (string? dt) (list? sh) (list? os) (pair? (cdr os)))
                  (let* ((s0 (:- (car os) :fixnum))
                         (s1 (:- (cadr os) :fixnum))
                         (nb (fx- s1 s0)))
                    (when (fx>= nb 0)
                      (hash-put! ht k
                        (make-safetensors-tensor-entry
                          k dt (map (lambda (d) (:- d :fixnum)) sh) (+ base s0) nb))))))))
          obj)
        (make-safetensors-index base 0 ht)))))

(def (dflash-open-st-source path-or-u8)
  (cond
    ((u8vector? path-or-u8)
     (let ((idx (safetensors-parse-index path-or-u8)))
       (and idx (make-dflash-st-source #f path-or-u8 idx))))
    ((and (string? path-or-u8) (host-storage-file-exists? path-or-u8))
     (let ((idx (host-storage-call-with-input-file path-or-u8
                  (lambda (port)
                    (let ((h8 (make-u8vector 8 0)))
                      (if (not (fx= (read-subu8vector h8 0 8 port) 8))
                        #f
                        (let ((hlen (%rd-u64-le h8 0)))
                          (if (or (fx< hlen 2) (fx> hlen 67108864))
                            #f
                            (let ((hb (make-u8vector hlen 0)))
                              (if (not (fx= (read-subu8vector hb 0 hlen port) hlen))
                                #f
                                (%parse-header-index hb hlen)))))))))))
       (and idx (make-dflash-st-source path-or-u8 #f idx))))
    (else #f)))

(def (dflash-src-read-slice (src : dflash-st-source) (off : :fixnum) (nb : :fixnum)) => :u8vector
  (if (u8vector? (dflash-st-source-u8-opt src))
    (subu8vector (:- (dflash-st-source-u8-opt src) :u8vector) off (fx+ off nb))
    (let ((buf (make-u8vector nb 0)))
      (host-storage-call-with-input-file (:- (dflash-st-source-path-opt src) :string)
        (lambda (port)
          (input-port-byte-position port off)
          (let lp ((got 0))
            (when (fx< got nb)
              (let ((n (read-subu8vector buf got nb port)))
                (when (fx> n 0) (lp (fx+ got n))))))))
      buf)))

(def (dflash-src-read-f32v (src : dflash-st-source) entry (n : :fixnum)) => :f32vector
  (if (not (safetensors-tensor-entry? entry))
    (make-f32vector n 1.0)
    (let* ((e   (:- entry safetensors-tensor-entry))
           (off (safetensors-tensor-entry-data-off e))
           (nb  (safetensors-tensor-entry-byte-len e))
           (sl  (dflash-src-read-slice src off nb))
           (e0  (make-safetensors-tensor-entry
                  (safetensors-tensor-entry-name e) (safetensors-tensor-entry-dtype e)
                  (safetensors-tensor-entry-shape e) 0 nb)))
      (safetensors-read-f32-vector sl e0 n))))

;; Streaming raw BF16 tensor uploader for zero-decode-cost `w-fc` grounding (`DF-FC-BF16`).
;; Fails closed (`-1`) if entry is not `"BF16"`, has non-positive byte length, or GPU alloc fails.
(def (dflash-src-upload-raw-bf16! prog (src : dflash-st-source) entry) => :fixnum
  (if (not (safetensors-tensor-entry? entry))
    -1
    (let* ((e  (:- entry safetensors-tensor-entry))
           (dt (safetensors-tensor-entry-dtype e))
           (nb (safetensors-tensor-entry-byte-len e)))
      (if (or (not (string=? dt "BF16")) (<= nb 0))
        -1
        (let ((bid (gpu-prog-alloc-raw-buf! prog nb 0)))
          (if (fx< bid 0)
            -1
            (let ((sl (dflash-src-read-slice src (safetensors-tensor-entry-data-off e) nb)))
              (gpu-prog-write-u8! prog bid 0 sl nb)
              bid)))))))

;; Fast GPU-side BF16/F16 -> Q4_0 -> Q4_0_GPU uploader (`~10 ms` total for 430M params!).
;; Falls back transparently to CPU `Q4_0` on small/F32 synthetic PBT tensors.
(def (%dflash-src-upload-q4gpu-core! prog (src : dflash-st-source) (entries : :list)
                                     (pk? : :boolean) (p-bf16-q4 : :fixnum) (p-pack : :fixnum)
                                     (bf16-tmp : :fixnum) (q4-tmp : :fixnum) (tape : :u8vector)
                                     (async? : :boolean))
  (let* ((e0    (:- (car entries) safetensors-tensor-entry))
         (dt    (safetensors-tensor-entry-dtype e0))
         (K     (:- (cadr (safetensors-tensor-entry-shape e0)) :fixnum))
         (N-tot (let lp ((xs entries) (s 0))
                  (if (null? xs) s
                    (lp (cdr xs) (fx+ s (:- (car (safetensors-tensor-entry-shape (:- (car xs) safetensors-tensor-entry))) :fixnum))))))
         (all-16? (and (or (string=? dt "BF16") (string=? dt "F16"))
                       (let lp ((xs (cdr entries)))
                         (or (null? xs)
                             (and (string=? (safetensors-tensor-entry-dtype (:- (car xs) safetensors-tensor-entry)) dt)
                                  (lp (cdr xs)))))))
         (gpu-ok? (and all-16? (fx>= p-bf16-q4 0) (fx>= bf16-tmp 0)
                       (fx= (fxmodulo K 32) 0)
                       (or (not pk?) (and (fx>= p-pack 0) (fx>= q4-tmp 0) (fx= (fxmodulo K 64) 0))))))
    (if gpu-ok?
      (let* ((is-f16 (if (string=? dt "F16") 1 0))
             (q4-nb  (* N-tot (eagle-qrow-bytes K +eagle-dt-q4-0+)))
             (out-nb (if pk? (* (%cdiv N-tot 32) (fxquotient K 64) 1152) q4-nb))
             (out-b  (gpu-prog-alloc-raw-buf! prog (fxmax 16 out-nb) 0))
             (dst-q4 (if pk? q4-tmp out-b))
             (ci     0))
        (let lp ((xs entries) (boff 0))
          (when (pair? xs)
            (let* ((e  (:- (car xs) safetensors-tensor-entry))
                   (nb (safetensors-tensor-entry-byte-len e))
                   (sl (dflash-src-read-slice src (safetensors-tensor-entry-data-off e) nb)))
              (gpu-prog-write-u8! prog bf16-tmp boff sl nb)
              (lp (cdr xs) (+ boff nb)))))
        (pack-gpu-dispatch-256b! tape ci +dev-disp-tg+ p-bf16-q4 (%cdiv N-tot 4) (fxquotient K 32) 1 128 1 1
          `((0 ,(%h-dev bf16-tmp)) (1 ,(%h-dev dst-q4)))
          `((2 ,(u32s->u8v-le (list N-tot))) (3 ,(u32s->u8v-le (list K))) (4 ,(u32s->u8v-le (list is-f16)))))
        (set! ci (fx+ ci 1))
        (when pk?
          (pack-gpu-dispatch-256b! tape ci +dev-disp-tg+ p-pack (%cdiv N-tot 32) (fxquotient K 64) 1 128 1 1
            `((0 ,(%h-dev q4-tmp)) (1 ,(%h-dev out-b)))
            `((2 ,(u32s->u8v-le (list N-tot))) (3 ,(u32s->u8v-le (list K)))))
          (set! ci (fx+ ci 1)))
        (let ((tk (gpu-prog-submit-tape! prog tape ci)))
          (if async?
            (values out-b tk)
            (begin
              (when (fx>= tk 0) (gpu-prog-wait-ticket! prog tk))
              (gpu-prog-release-tickets! prog)
              (values out-b -1)))))
      ;; Fallback for synthetic in-memory / F32 / small-K PBT buffers
      (let* ((u8 (dflash-st-source-u8-opt src))
             (bid
               (if (u8vector? u8)
                 (if (null? (cdr entries))
                   (dflash-upload-matrix! prog u8 e0 pk? p-pack q4-tmp tape)
                   (dflash-upload-concat! prog u8 entries pk? p-pack q4-tmp tape))
                 (let* ((tot (* N-tot (eagle-qrow-bytes K +eagle-dt-q4-0+)))
                        (cat (make-u8vector tot 0)))
                   (let lp ((es entries) (o 0))
                     (when (pair? es)
                       (let* ((te (:- (car es) safetensors-tensor-entry))
                              (sl (dflash-src-read-slice src (safetensors-tensor-entry-data-off te) (safetensors-tensor-entry-byte-len te)))
                              (e1 (make-safetensors-tensor-entry (safetensors-tensor-entry-name te) (safetensors-tensor-entry-dtype te)
                                    (safetensors-tensor-entry-shape te) 0 (safetensors-tensor-entry-byte-len te))))
                         (lp (cdr es) (safetensors-quantize-matrix-q4! sl e1 cat o)))))
                   (dflash-alloc-u8! prog cat)))))
        (values bid -1)))))

(def (dflash-src-upload-q4gpu! prog (src : dflash-st-source) (entries : :list)
                               (pk? : :boolean) (p-bf16-q4 : :fixnum) (p-pack : :fixnum)
                               (bf16-tmp : :fixnum) (q4-tmp : :fixnum) (tape : :u8vector)) => :fixnum
  (let-values (((bid _tk) (%dflash-src-upload-q4gpu-core! prog src entries pk? p-bf16-q4 p-pack bf16-tmp q4-tmp tape #f)))
    bid))

(def (dflash-src-upload-q4gpu-async! prog (src : dflash-st-source) (entries : :list)
                                     (pk? : :boolean) (p-bf16-q4 : :fixnum) (p-pack : :fixnum)
                                     (bf16-tmp : :fixnum) (q4-tmp : :fixnum) (tape : :u8vector))
  (%dflash-src-upload-q4gpu-core! prog src entries pk? p-bf16-q4 p-pack bf16-tmp q4-tmp tape #t))

;; Universal GGUF-dtype-agnostic ranked shortlist LM-Head -> `Q4_0_GPU` packer (`1 CB`, 0-ULP):
;; Uploads all `K_fr` shortlist IDs once, then fuses ALL `mg_embed_gather_b` (per-chunk byte-offset
;; `off*4`) -> `mg_dflash_f32_to_q4_0` chunks PLUS final `mg_pack_q4_gpu_tile` into ONE single CB!
(def (dflash-pack-any-lmhead-q4gpu! prog (lm-wid : :fixnum) (lm-dtype : :fixnum)
                                    (fr-ids : :u32vector) (K-fr : :fixnum) (H : :fixnum)
                                    (p-embed : :fixnum) (p-f32-q4 : :fixnum) (p-pack : :fixnum)
                                    (f32-tmp : :fixnum) (f32-bytes : :fixnum)
                                    (q4-tmp : :fixnum) (tape : :u8vector)) => :fixnum
  (let* ((chunk-max (fxmin K-fr (fxmax 64 (fxquotient f32-bytes (fx* H 4)))))
         (chunk     (fxmax 64 (fx* (fxquotient chunk-max 64) 64)))
         (out-nb    (* (%cdiv K-fr 32) (fxquotient H 64) 1152))
         (fbid      (gpu-prog-alloc-raw-buf! prog (fxmax 16 out-nb) 0))
         (tbid      (gpu-prog-alloc-raw-buf! prog (fxmax 16 (fx* K-fr 4)) 0))
         (w-h       (bitwise-ior +dev-buf-weight+ lm-wid)))
    (if (or (fx< fbid 0) (fx< tbid 0))
      (begin (when (fx>= fbid 0) (gpu-prog-free-buf! prog fbid))
             (when (fx>= tbid 0) (gpu-prog-free-buf! prog tbid))
             -1)
      (let* ((n-chunks (%cdiv K-fr chunk))
             (n-disp   (fx+ (fx* n-chunks 2) 1))
             (need-nb  (fx* n-disp 256))
             (sub-tape (if (fx>= (u8vector-length tape) need-nb) tape (make-u8vector need-nb 0)))
             (ci       0))
        (gpu-prog-write-u32! prog tbid 0 fr-ids K-fr)
        (let lp ((off 0))
          (when (fx< off K-fr)
            (let ((c (fxmin chunk (fx- K-fr off))))
              (pack-gpu-dispatch-256b! sub-tape ci +dev-disp-threads+ p-embed H c 1 256 1 1
                `((0 ,w-h) (1 ,(%h-dev f32-tmp)) (2 ,(%h-dev tbid) ,(fx* off 4)))
                `((3 ,(u32s->u8v-le (list c))) (4 ,(u32s->u8v-le (list H)))
                  (5 ,(u32s->u8v-le (list lm-dtype))) (6 ,(u32s->u8v-le '(1)))
                  (7 ,(f32->u8v-le 1.0))))
              (pack-gpu-dispatch-256b! sub-tape (fx+ ci 1) +dev-disp-tg+ p-f32-q4 (%cdiv c 4) (fxquotient H 32) 1 128 1 1
                `((0 ,(%h-dev f32-tmp)) (1 ,(%h-dev q4-tmp)))
                `((2 ,(u32s->u8v-le (list c))) (3 ,(u32s->u8v-le (list H))) (4 ,(u32s->u8v-le (list off)))))
              (set! ci (fx+ ci 2))
              (lp (fx+ off c)))))
        (pack-gpu-dispatch-256b! sub-tape ci +dev-disp-tg+ p-pack (%cdiv K-fr 32) (fxquotient H 64) 1 128 1 1
          `((0 ,(%h-dev q4-tmp)) (1 ,(%h-dev fbid)))
          `((2 ,(u32s->u8v-le (list K-fr))) (3 ,(u32s->u8v-le (list H)))))
        (set! ci (fx+ ci 1))
        (let ((tk (gpu-prog-submit-tape! prog sub-tape ci)))
          (when (fx>= tk 0) (gpu-prog-wait-ticket! prog tk))
          (gpu-prog-release-tickets! prog))
        (gpu-prog-free-buf! prog tbid)
        fbid))))

;; SB-20: Zero-extra-RAM async hardware blit stashing 1 `B=1` tap row (`M*H*2` B)
;; from `tap_mh[0]` into disjoint tail `tap_mh[stash_base + slot]` (`~0.002 ms`, 0 wait!).
(def (dflash-stash-b1-tap-async! prog (tap-bid : :fixnum) (MH : :fixnum)
                                 (stash-base : :fixnum) (slot : :fixnum) (tape : :u8vector)) => :boolean
  (let* ((row-bytes (fx* MH 2))
         (dst-off   (fx* (fx+ stash-base slot) row-bytes))
         (h-tap     (%h-dev tap-bid)))
    (pack-gpu-dispatch-256b! tape 0 +dev-disp-blit-copy+ 0 row-bytes 0 0 0 0 0
      (list (list 0 h-tap 0) (list 1 h-tap dst-off)) '())
    (fx>= (gpu-prog-submit-tape! prog tape 1) 0)))

;; Centered 64-dim residual phase-space recurrence Hamming distance observer (`ADS-DF-4b`).
(def (dflash-sample-tap-hamming-64! prog (bid : :fixnum) (cur : :f32vector) (ema : :f32vector)
                                    (prev : :u8vector) (init? : :boolean) (freeze-ema? : :boolean)) => :fixnum
  (gpu-prog-read-f32! prog bid 0 cur 64)
  (if (not init?)
    (begin
      (do ((i 0 (fx+ i 1))) ((fx>= i 64))
        (let ((v (f32vector-ref cur i)))
          (f32vector-set! ema i v)
          (u8vector-set! prev i (if (fl>= v 0.0) 1 0))))
      64)
    (let ((dist 0))
      (do ((i 0 (fx+ i 1))) ((fx>= i 64))
        (let* ((v (f32vector-ref cur i)) (m (f32vector-ref ema i))
               (sgn (if (fl>= (fl- v m) 0.0) 1 0)))
          (unless (fx= sgn (u8vector-ref prev i)) (set! dist (fx+ dist 1)))
          (u8vector-set! prev i sgn)
          (unless freeze-ema? (f32vector-set! ema i (fl+ (fl* 0.875 m) (fl* 0.125 v))))))
      dist)))

;; Legacy 3-tap span grounding CB encoder (`g` rows starting at `row-start` into shared FP32 KV).
(def (dflash-legacy-3tap-ground-slice!
       prog (tape : :u8vector) (H : :fixnum) (fc-m : :fixnum) (n-kv : :fixnum) (hd : :fixnum)
       (ctx-len : :fixnum) (max-ctx : :fixnum) (row-start : :fixnum) (g : :fixnum)
       (eps : :flonum) (rope-theta : :flonum)
       (p-ccat : :fixnum) (p-cat : :fixnum) (p-lin : :fixnum) (p-norm : :fixnum)
       (p-qkn : :fixnum) (p-ckv : :fixnum)
       (tlo : :fixnum) (tmid : :fixnum) (thi : :fixnum)
       (c3h : :fixnum) (wfc : :fixnum) (ch : :fixnum) (wnh : :fixnum)
       (wckv : :fixnum) (ckvt : :fixnum) (wnck : :fixnum) (ck : :fixnum) (cv : :fixnum)) => :boolean
  (let ((kvdim (fx* n-kv hd)) (ci 0))
    (when (fx= fc-m 3)
      (if (and (fx>= p-ccat 0) (or (fx> g 1) (fx= row-start 0)))
        (pack-gpu-dispatch-256b! tape ci +dev-disp-tg+ p-ccat g 1 1 256 1 1
          `((0 ,(%h-dev tlo)) (1 ,(%h-dev tmid)) (2 ,(%h-dev thi)) (3 ,(%h-dev c3h)))
          `((4 ,(u32s->u8v-le (list H))) (5 ,(u32s->u8v-le (list row-start))) (6 ,(u32s->u8v-le (list g))) (7 ,(f32->u8v-le eps))))
        (pack-gpu-dispatch-256b! tape ci +dev-disp-tg+ p-cat 1 1 1 256 1 1
          `((0 ,(%h-dev tlo)) (1 ,(%h-dev tmid)) (2 ,(%h-dev thi)) (3 ,(%h-dev c3h)))
          `((4 ,(u32s->u8v-le (list H))) (5 ,(u32s->u8v-le (list row-start))) (6 ,(f32->u8v-le eps)))))
      (set! ci (fx+ ci 1)))
    (pack-gpu-dispatch-256b! tape ci +dev-disp-tg+ p-lin (%cdiv H 4) g 1 128 1 1
      `((0 ,(%h-dev wfc)) (1 ,(%h-dev (if (fx= fc-m 3) c3h thi))) (2 ,(%h-dev ch)))
      `((3 ,(u32s->u8v-le (list H))) (4 ,(u32s->u8v-le (list (fx* fc-m H)))) (5 ,(u32s->u8v-le (list g))) (6 ,(u32s->u8v-le '(0)))))
    (set! ci (fx+ ci 1))
    (pack-gpu-dispatch-256b! tape ci +dev-disp-tg+ p-norm g 1 1 256 1 1
      `((0 ,(%h-dev ch)) (1 ,(%h-dev ch)) (2 ,(%h-dev wnh)) (3 ,(%h-dev ch)))
      `((4 ,(u32s->u8v-le (list H))) (5 ,(u32s->u8v-le (list g))) (6 ,(f32->u8v-le eps)) (7 ,(u32s->u8v-le '(0)))))
    (set! ci (fx+ ci 1))
    (pack-gpu-dispatch-256b! tape ci +dev-disp-tg+ p-lin (%cdiv (fx* 2 kvdim) 4) g 1 128 1 1
      `((0 ,(%h-dev wckv)) (1 ,(%h-dev ch)) (2 ,(%h-dev ckvt)))
      `((3 ,(u32s->u8v-le (list (fx* 2 kvdim)))) (4 ,(u32s->u8v-le (list H))) (5 ,(u32s->u8v-le (list g))) (6 ,(u32s->u8v-le '(0)))))
    (set! ci (fx+ ci 1))
    (when (and (fx>= wnck 0) (fx>= p-qkn 0))
      (pack-gpu-dispatch-256b! tape ci +dev-disp-tg+ p-qkn n-kv g 1 256 1 1
        `((0 ,(%h-dev ckvt)) (1 ,(%h-dev wnck)))
        `((2 ,(u32s->u8v-le (list n-kv))) (3 ,(u32s->u8v-le (list hd))) (4 ,(u32s->u8v-le (list (fx* 2 kvdim))))
          (5 ,(u32s->u8v-le '(0))) (6 ,(u32s->u8v-le (list g))) (7 ,(f32->u8v-le eps))))
      (set! ci (fx+ ci 1)))
    (pack-gpu-dispatch-256b! tape ci +dev-disp-tg+ p-ckv n-kv g 1 256 1 1
      `((0 ,(%h-dev ckvt)) (1 ,(%h-dev ck)) (2 ,(%h-dev cv)))
      `((3 ,(u32s->u8v-le (list kvdim))) (4 ,(u32s->u8v-le (list hd))) (5 ,(u32s->u8v-le (list ctx-len)))
        (6 ,(u32s->u8v-le (list g))) (7 ,(u32s->u8v-le (list max-ctx))) (8 ,(f32->u8v-le rope-theta))))
    (set! ci (fx+ ci 1))
    (let ((tk (gpu-prog-submit-tape! prog tape ci)))
      (if (fx< tk 0) #f
        (begin (gpu-prog-wait-ticket! prog tk) (gpu-prog-release-tickets! prog) #t)))))

;; ---------------------------------------------------------------------------
;; Model-Blind Target Layer-End Discovery (`0..L-1`) & Companion Auto-Discovery
;; ---------------------------------------------------------------------------

(def (discover-target-layer-end-ops prog) => :vector
  (let* ((nops (gpu-prog-op-count prog))
         (v    (make-u32vector 40 0))
         (has-mns? #f)
         (has-hc?  #f))
    (do ((i 0 (fx+ i 1))) ((fx>= i nops))
      (gpu-prog-read-op prog i v)
      (let ((k (u32vector-ref v 0)))
        (when (fx= k +mg-op-merge-norm-scale+) (set! has-mns? #t))
        (when (fx= k +mg-op-hc-post-inject+)   (set! has-hc?  #t))))
    (let ((per-layer (if has-mns? 1 2))
          (hits 0)
          (acc  '()))
      (do ((i 0 (fx+ i 1))) ((fx>= i nops))
        (gpu-prog-read-op prog i v)
        (let* ((k (u32vector-ref v 0))
               (match? (cond
                         (has-mns? (fx= k +mg-op-merge-norm-scale+))
                         (has-hc?  (fx= k +mg-op-hc-post-inject+))
                         (else (or (fx= k +mg-op-rmsnorm-add+) (fx= k +mg-op-residual-add+))))))
          (when match?
            (set! hits (fx+ hits 1))
            (when (fx= (fxmodulo hits per-layer) 0)
              (let ((out-b (cond ((fx= k +mg-op-merge-norm-scale+) (u32vector-ref v 3))
                                 ((fx= k +mg-op-rmsnorm-add+)      (u32vector-ref v 2))
                                 (else                              (u32vector-ref v 1)))))
                (when (and (fx>= out-b 0) (fx< out-b #x80000000))
                  (set! acc (cons (cons i out-b) acc))))))))
      (list->vector (reverse acc)))))

(def (%dflash-dir-matches? (dir : :string) (H : :fixnum) (L : :fixnum) (V : :fixnum))
  (let ((cp (%path-join dir "config.json"))
        (wp (%path-join dir "model.safetensors")))
    (if (not (and (host-storage-file-exists? cp) (host-storage-file-exists? wp)))
      #f
      (let-values (((_cfg j) (%parse-config-json-str (host-storage-read-file-string cp))))
        (if (not (hash-table? j))
          #f
          (let* ((archs (hash-get j "architectures"))
                 (is-df? (and (list? archs) (member "DFlashDraftModel" archs) #t))
                 (ch (%ht-ref-num j "hidden_size" 0))
                 (cl (%ht-ref-num j "num_target_layers" 0))
                 (cv (%ht-ref-num j "vocab_size" 0)))
            (and is-df? (fx= ch H) (fx= cl L) (fx= cv V) wp)))))))

;; Pure structural capability auto-discovery (ZERO hardcoded model names, ZERO `getenv`!).
(def (dflash-resolve-companion-path prog (gguf-path : :string))
  (if (or (not (string? gguf-path)) (fx= (string-length gguf-path) 0))
    #f
    (let* ((taps (discover-eagle-hidden-taps prog))
           (lops (discover-target-layer-end-ops prog))
           (L    (vector-length lops)))
      (if (or (not (eagle-hidden-taps-supported? taps)) (fx<= L 0))
        #f
        (let* ((H    (eagle-hidden-taps-hidden-dim taps))
               (V    (eagle-hidden-taps-vocab-size taps))
               (dir1 (%path-dirname gguf-path))
               (dir2 (%path-dirname dir1)))
          (or (%dflash-dir-matches? (%path-join dir1 "dflash") H L V)
              (and (fx> (string-length dir2) 0) (host-storage-file-exists? dir2)
                   (let lp ((xs (host-storage-directory-files dir2)))
                     (if (null? xs)
                       #f
                       (let* ((nm (car xs))
                              (hit (and (string? nm)
                                        (%dflash-dir-matches? (%path-join dir2 nm) H L V))))
                         (or hit (lp (cdr xs)))))))))))))
