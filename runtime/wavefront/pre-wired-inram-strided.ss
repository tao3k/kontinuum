;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/wavefront/pre-wired-inram-strided
;;;
;;; Pure-Scheme In-RAM Zero-Copy Contiguous Strided 1-CB MoE Engine
;;; (`AR-2, AR-3, AR-4, AR-6, AR-8, AR-9` in `runtime/wavefront/pre-wired-inram-strided.ss`).
;;;
;;; Eliminates ALL three in-RAM MoE bottlenecks without a single line of C/FFI:
;;;   1. Contiguous Zero-Copy Binding (`AR-2`): binds 1 contiguous `mmap` buffer
;;;      per MoE tensor per layer (`2*L = 60` buffers for 30L Gemma-4-26B instead
;;;      of 5,700 fragmented per-expert `bit-62` slices; 0 staging copies, 0 evictions).
;;;   2. Pure-Scheme Strided 64-Bit `e2addr` Hydration (`AR-6`): writes slot 0's
;;;      `MTLBuffer.gpuAddress + bo`, reads back the 64-bit base once, and populates
;;;      ALL `E` experts `base + e * stride` into `e2addr_gu`/`e2addr_dn` at init.
;;;   3. True 1-CB Multi-Layer Execution (`AR-3`, `AR-4`, `AR-9`):
;;;      - `B >= min-verify-grouped-gemm-batch` (`8..512`): packs ALL `m` MoE layers
;;;        (Attention + Dense FFN + Router + GPU Bucket-Sort + Indirect `simdgroup_matrix`
;;;        8x8 Grouped GEMM GU/DN + Reduce-K + Residual + Tail/LM-Head) into ONE SINGLE
;;;        Metal Command Buffer (`0` CPU layer syncs, `0` micro-waves, `0` staging copies!).
;;;      - `1 <= B < min-verify-grouped-gemm-batch` (`1..7`): cached 1-CB Indirect MoE
;;;        superblock across ALL `m` layers with `100%` resident `e2addr` (`0` misses,
;;;        `0` rollbacks, `0` `save-x` blits, `0` `miss-flag` readback waits!).
;;;
;;; Strictly ZERO C/FFI, ZERO `std/` additions, ZERO model-name hardcodes.

(import (only-in :clan/poo/object .@)
        (only-in :clan/poo/object/state object-state-revision)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops pack-gpu-dispatch-256b!)
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
                 host-os-detailed-memory-telemetry
                 host-memory-telemetry-total-ram-mib
                 host-memory-telemetry-effective-avail-mib
                 host-memory-telemetry-gpu-working-set-cap-mib
                 host-memory-telemetry-kernel-pressure-level
                 host-memory-telemetry-swapout-pages-per-s)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/residency-stratum-policy
                 wavefront-thermodynamic-stratum-inram-working-set-mib
                 wavefront-thermodynamic-stratum-over-ram-regime?
                 wavefront-inram-clean-mmap-admissible?)
        (only-in :tao3k/kontinuum/std/lease/fused-prefill-verify-and-hotcore-closure
                 fp-lmhead-row-offset)
        (only-in :tao3k/kontinuum/std/algorithms/expert-slab-single-cb-and-cold-boot-policy
                 current-fused-lmhead-tail-tape
                 bounded-kl-b1-effective-floor-q16
                 single-cb-row-floor-q16)
        (only-in "wavefront-residency-algebra.ss" ect-moe-shannon-k-min)
        (only-in :tao3k/kontinuum/std/decoding/objects
                 inram-prefill-effective-cert-rank)
        (only-in :tao3k/kontinuum/std/algorithms/concurrent-tape-dag
                 make-dag-access make-dag-node
                 dag-extract-conservative-node
                 dag-compile-segmented-concurrent-tape!)
        (only-in :tao3k/kontinuum/runtime/concurrency/ws-steal-pool
                 default-ws-pool-for-each-range!)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/inram-strided-policy
                 WavefrontInRamStridedPolicy.
                 wavefront-inram-strided-admissible?
                 wavefront-inram-min-verify-gg-batch
                 wavefront-inram-coal-aware-min-verify-gg-batch
                 wavefront-inram-zero-ulp-coal-ind-admissible?
                 wavefront-inram-asymmetric-row-floors
                 wavefront-inram-speculative-union-cap
                 wavefront-inram-adaptive-union-cap-pct
                 wavefront-inram-mi-preserving-union-cap-pct
                 wavefront-inram-effective-union-cap-pct
                 wavefront-inram-concurrent-dag-enabled?
                 wavefront-inram-strided-dispatch-mode
                 wavefront-strided-expert-addr)
        "gguf-mmap-store.ss"
        "device-program.ss"
        "unified-wave-compiler.ss"
        "graph-dispatch-encoder.ss"
        "expert-slab-coalesced-ind.ss"
        "expert-slab-hot-reload.ss"
        "expert-slab-split-ind.ss"
        "pre-wired-transient-staging.ss"
        "pre-wired-split-moe-ops.ss"
        "pre-wired-grouped-gemm-dispatch.ss")

(export
  (struct-out pre-wired-inram-strided-ctx)
  inram-recurrent-save-flag
  pre-wired-inram-strided-create!
  pre-wired-inram-strided-prewarm-ind-cache!
  pre-wired-inram-strided-submit-1cb!
  pre-wired-inram-strided-emit-oopp-op!
  pre-wired-inram-strided-close!
  pre-wired-inram-strided-stats)

;; Pure Lean-bound recurrent GDN snapshot submit flag (`inram_indcache_recurrent_key_and_save_flag_sound`):
;; forwards `save_recur_in = 1` to `gpu-prog-submit-tape!` whenever `save-recur-in?` is armed
;; and the submitted range reaches `nops`, matching `graph-tape-submit-range-raw!` bit-for-bit!
(def (inram-recurrent-save-flag (save-recur-in? : :boolean) (op-end : :fixnum) (nops : :fixnum)) => :fixnum
  (if (and save-recur-in? (fx= op-end nops)) 1 0))

(declare (block) (standard-bindings) (extended-bindings))

(def +ir-wgg-tier1+      #xFFFFFFFE)
(def +ir-wgg-max-exp+    512)
(def +ir-indir-gu-a-off+ 24)
(def +ir-indir-dn-a-off+ 36)
(def +ir-q16-exact+      65536)

(def (%h-dev (bid : :fixnum)) => :fixnum (bitwise-ior +dev-buf-device+ bid))
(def (%ceil-div (a : :fixnum) (b : :fixnum)) => :fixnum
  (if (or (fx<= a 0) (fx<= b 0)) 0 (fxquotient (fx+ a (fx- b 1)) b)))

(defstruct pre-wired-inram-strided-ctx
  ((n-layers       : :fixnum)
   (n-experts      : :fixnum)
   (split-gu?      : :boolean)
   (stg-up         : :t)
   (full-gu-wids   : :s32vector)
   (full-up-wids   : :s32vector)
   (full-dn-wids   : :s32vector)
   (tape-u8        : :u8vector)
   (tape-cap       : :fixnum)
   (ind-cache      : :t)
   (ind-cache-enc  : :t)
   (ind-cache-rev  : :fixnum)
   (prefill-1cb    : :fixnum)
   (decode-1cb     : :fixnum)
   (verify-gg-1cb  : :fixnum)
   (dag-tapes      : :fixnum)
   (dag-bars-emit  : :fixnum)
   (dag-bars-saved : :fixnum)
   (closed?        : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#pre-wired-inram-strided-ctx)

(def (%ir-ensure-tape! (ctx : pre-wired-inram-strided-ctx) (need : :fixnum)) => :u8vector
  (if (fx<= need (pre-wired-inram-strided-ctx-tape-cap ctx))
    (pre-wired-inram-strided-ctx-tape-u8 ctx)
    (let* ((nc (let lp ((c (fxmax 1024 (pre-wired-inram-strided-ctx-tape-cap ctx))))
                 (if (fx>= c need) c (lp (fx* c 2)))))
           (nt (make-u8vector (fx* nc +dev-disp-bytes+) 0)))
      (set! (pre-wired-inram-strided-ctx-tape-u8 ctx) nt)
      (set! (pre-wired-inram-strided-ctx-tape-cap ctx) nc)
      nt)))

;; Pure-Scheme `AR-6` strided 64-bit GPU address hydration (`0` C/FFI additions!).
;; Reads exact 64-bit `MTLBuffer.gpuAddress + bo` of `full-wid` at slot 0 and writes
;; `base + e * stride` for ALL `e = 0 .. E-1`.
(def (%hydrate-strided-e2addr! prog (e2-bid : :fixnum) (full-wid : :fixnum)
                               (E : :fixnum) (stride : :integer)) => :boolean
  (let ((rc (gpu-prog-write-handle-gpu-addr! prog e2-bid 0 (bitwise-ior +dev-buf-weight+ full-wid))))
    (if (not (and (fixnum? rc) (fx= rc 0)))
      #f
      (let ((tmp2 (make-u32vector 2 0)))
        (gpu-prog-read-u32! prog e2-bid 0 tmp2 2)
        (let* ((lo     (u32vector-ref tmp2 0))
               (hi     (u32vector-ref tmp2 1))
               (base64 (+ lo (* hi 4294967296))))
          (if (<= base64 0)
            #f
            (let ((out (make-u32vector (fx* E 2) 0)))
              (do ((e 0 (fx+ e 1))) ((fx>= e E))
                (let ((a (wavefront-strided-expert-addr base64 e stride)))
                  (u32vector-set! out (fx* e 2) (bitwise-and a #xFFFFFFFF))
                  (u32vector-set! out (fx+ (fx* e 2) 1) (bitwise-and (arithmetic-shift a -32) #xFFFFFFFF))))
              (gpu-prog-write-u32! prog e2-bid 0 out (fx* E 2))
              #t)))))))

(def (%find-seg-tpl (enc : graph-tape-encoder) (su : :u8vector))
  (let ((ht (graph-tape-encoder-tape-cache enc)))
    (and (hash-table? ht)
         (let/cc ret
           (hash-for-each
             (lambda (_k v)
               (when (and (compiled-tape-template? v)
                          (eq? (compiled-tape-template-tape-u8 (:- v compiled-tape-template)) su))
                 (ret v)))
             ht)
           #f))))

;; Create and hydrate In-RAM Zero-Copy Strided 1-CB context if compute weights fit RAM (`AR-2`, `SB-4`).
;; Supports both fused (`gate_up`, `down`) and split (`gate`, `up`, `down`, e.g. cold-PLE-decoupled 35B).
(def (pre-wired-inram-strided-create!
       prog store stg gg-ctx (nl : :fixnum) (E : :fixnum) (lays : :vector)
       (lay-split?-fn : :procedure)
       (lay-gu-path-fn : :procedure) (lay-gu-off-fn : :procedure) (lay-gu-stride-fn : :procedure)
       (lay-dn-path-fn : :procedure) (lay-dn-off-fn : :procedure) (lay-dn-stride-fn : :procedure)
       (stg-up #f) (lay-up-path-fn #f) (lay-up-off-fn #f) (lay-up-stride-fn #f)
       (dkvmib : :fixnum := 0))
  (let* ((pol      WavefrontInRamStridedPolicy.)
         (max-pct  (:- (.@ pol inram-max-file-ram-pct) :fixnum))
         (file-b   (if store (gguf-mmap-store-compute-bytes store) 0))
         (ovl-b    (if store (gguf-mmap-store-overlay-bytes store) 0))
         (comp-mib (if (> file-b 0) (:- (quotient (+ file-b 1048575) 1048576) :fixnum) 0))
         (ovl-mib  (if (> ovl-b 0) (:- (quotient (+ ovl-b 1048575) 1048576) :fixnum) 0))
         (smib     (fx+ (if (pre-wired-transient-staging? stg) (pre-wired-transient-staging-staging-mib (:- stg pre-wired-transient-staging)) 0)
                        (if (pre-wired-split-up-staging? stg-up) (pre-wired-split-up-staging-staging-mib (:- stg-up pre-wired-split-up-staging)) 0)))
         ;; Clean-file read-only working set strictly excludes unused Over-RAM staging ring (`PB-1`).
         (file-mib (wavefront-thermodynamic-stratum-inram-working-set-mib comp-mib 0 0 ovl-mib 450))
         (tel      (host-os-detailed-memory-telemetry))
         (ram-mib  (host-memory-telemetry-total-ram-mib tel))
         (gcap-mib (host-memory-telemetry-gpu-working-set-cap-mib tel))
         (eav-mib  (host-memory-telemetry-effective-avail-mib tel))
         (press    (host-memory-telemetry-kernel-pressure-level tel))
         (swp      (host-memory-telemetry-swapout-pages-per-s tel))
         (clean-ok? (wavefront-inram-clean-mmap-admissible?
                      comp-mib ovl-mib 450 (fxmax 0 dkvmib) smib ram-mib gcap-mib eav-mib press swp))
         (has-rec? (and (gpu-prog-has-recurrent? prog) #t))
         (sp0?     (and (fx> nl 0) (and (lay-split?-fn (vector-ref lays 0)) #t)))
         (ind-f    (and (not sp0?) (pre-wired-transient-staging? stg)
                        (pre-wired-transient-staging-ind-table (:- stg pre-wired-transient-staging))))
         (ind-s    (and sp0? (pre-wired-split-up-staging? stg-up)
                        (pre-wired-split-up-staging-ind-table (:- stg-up pre-wired-split-up-staging))))
         (ind-ok?  (if sp0?
                     (and (expert-slab-split-ind-table? ind-s)
                          (not (expert-slab-split-ind-table-closed? (:- ind-s expert-slab-split-ind-table)))
                          (procedure? lay-up-path-fn) (procedure? lay-up-off-fn) (procedure? lay-up-stride-fn))
                     (and (expert-slab-ind-table? ind-f)
                          (not (expert-slab-ind-table-closed? (:- ind-f expert-slab-ind-table))))))
         (gg-ok?   (and (pre-wired-grouped-gemm-ctx? gg-ctx)
                        (not (pre-wired-grouped-gemm-ctx-closed? (:- gg-ctx pre-wired-grouped-gemm-ctx)))))
         (admit?   (and clean-ok?
                        (if sp0?
                          (and (fx> file-mib 0) (fx> ram-mib 0) (fx> nl 0) (fx> E 0) (fx<= E 512)
                               gg-ok? ind-ok? (<= (* file-mib 100) (* ram-mib max-pct)))
                          (wavefront-inram-strided-admissible?
                            file-mib ram-mib nl E has-rec? gg-ok? ind-ok? max-pct)))))
    (if (not admit?)
      #f
      (let* ((gbufs   (if sp0?
                        (expert-slab-split-ind-table-e2addr-g-bufs (:- ind-s expert-slab-split-ind-table))
                        (expert-slab-ind-table-e2addr-gu-bufs (:- ind-f expert-slab-ind-table))))
             (ubufs   (and sp0? (expert-slab-split-ind-table-e2addr-u-bufs (:- ind-s expert-slab-split-ind-table))))
             (dbufs   (if sp0?
                        (expert-slab-split-ind-table-e2addr-d-bufs (:- ind-s expert-slab-split-ind-table))
                        (expert-slab-ind-table-e2addr-dn-bufs (:- ind-f expert-slab-ind-table))))
             (mf-buf  (if sp0?
                        (expert-slab-split-ind-table-miss-flag-buf (:- ind-s expert-slab-split-ind-table))
                        (expert-slab-ind-table-miss-flag-buf (:- ind-f expert-slab-ind-table))))
             (gg      (:- gg-ctx pre-wired-grouped-gemm-ctx))
             (wsb     (pre-wired-grouped-gemm-ctx-wave-src-buf gg))
             (gu-wids (make-s32vector nl -1))
             (up-wids (make-s32vector (if sp0? nl 0) -1))
             (dn-wids (make-s32vector nl -1))
             (wsrc-all (make-u32vector E +ir-wgg-tier1+))
             (ok?     #t))
        (do ((l 0 (fx+ l 1))) ((or (not ok?) (fx>= l nl)))
          (let* ((lay  (vector-ref lays l))
                 (gwid (gpu-prog-bind-file-slice! prog (lay-gu-path-fn lay) (lay-gu-off-fn lay) (* E (lay-gu-stride-fn lay))))
                 (uwid (if sp0? (gpu-prog-bind-file-slice! prog (lay-up-path-fn lay) (lay-up-off-fn lay) (* E (lay-up-stride-fn lay))) 0))
                 (dwid (gpu-prog-bind-file-slice! prog (lay-dn-path-fn lay) (lay-dn-off-fn lay) (* E (lay-dn-stride-fn lay)))))
            (if (or (fx< gwid 0) (fx< uwid 0) (fx< dwid 0))
              (begin
                (when (fx>= gwid 0) (gpu-prog-unbind-weight-slice! prog gwid))
                (when (and sp0? (fx>= uwid 0)) (gpu-prog-unbind-weight-slice! prog uwid))
                (when (fx>= dwid 0) (gpu-prog-unbind-weight-slice! prog dwid))
                (set! ok? #f))
              (begin
                (s32vector-set! gu-wids l gwid)
                (when sp0? (s32vector-set! up-wids l uwid))
                (s32vector-set! dn-wids l dwid)
                (unless (and (%hydrate-strided-e2addr! prog (s32vector-ref gbufs l) gwid E (lay-gu-stride-fn lay))
                             (or (not sp0?) (%hydrate-strided-e2addr! prog (s32vector-ref ubufs l) uwid E (lay-up-stride-fn lay)))
                             (%hydrate-strided-e2addr! prog (s32vector-ref dbufs l) dwid E (lay-dn-stride-fn lay)))
                  (set! ok? #f))
                (when ok?
                  (gpu-prog-write-u32! prog wsb (fx* l (fx* +ir-wgg-max-exp+ 4)) wsrc-all E))))))
        (if (not ok?)
          (begin
            (do ((l 0 (fx+ l 1))) ((fx>= l nl))
              (when (fx>= (s32vector-ref gu-wids l) 0) (gpu-prog-unbind-weight-slice! prog (s32vector-ref gu-wids l)))
              (when (and sp0? (fx>= (s32vector-ref up-wids l) 0)) (gpu-prog-unbind-weight-slice! prog (s32vector-ref up-wids l)))
              (when (fx>= (s32vector-ref dn-wids l) 0) (gpu-prog-unbind-weight-slice! prog (s32vector-ref dn-wids l))))
            #f)
          (begin
            (gpu-prog-write-u32! prog mf-buf 0 (make-u32vector 1 0) 1)
            (make-pre-wired-inram-strided-ctx
              nl E sp0? stg-up gu-wids up-wids dn-wids
              (make-u8vector (fx* 1024 +dev-disp-bytes+) 0) 1024
              (make-hash-table) #f -1
              0 0 0 0 0 0 #f)))))))

(def (%ir-cache-key (ctx : pre-wired-inram-strided-ctx) prog (enc : graph-tape-encoder) tag
                    (B : :fixnum) (op-start : :fixnum) (op-end : :fixnum) (lm? : :boolean) (akb : :fixnum)
                    (fl-root : :fixnum := +ir-q16-exact+) (fl-spec : :fixnum := +ir-q16-exact+) (kmin : :fixnum := 0)
                    (bk-buf : :fixnum := -1) (u-cap : :fixnum := 0))
  (let* ((comp? (graph-tape-oopp-compacted? enc))
         (rev   (fx+ (object-state-revision (graph-tape-encoder-lib-state enc))
                     (object-state-revision (graph-tape-encoder-tape-state enc)))))
    ;; Allow compacted decode/verify waves (`B <= 16`) to hit `ind-cache` with exact per-layer
    ;; OOPP KV-pos patching (`graph-tape-patch-oopp-kv-pos!`), eliminating 40-layer cache thrash.
    (if (and comp? (fx> B 16))
      #f
      (begin
        (when (or (not (eq? enc (pre-wired-inram-strided-ctx-ind-cache-enc ctx)))
                  (not (fx= rev (pre-wired-inram-strided-ctx-ind-cache-rev ctx))))
          (hash-clear! (pre-wired-inram-strided-ctx-ind-cache ctx))
          (set! (pre-wired-inram-strided-ctx-ind-cache-enc ctx) enc)
          (set! (pre-wired-inram-strided-ctx-ind-cache-rev ctx) rev))
        (let* ((rw (graph-tape-encoder-op-rewriter enc)) (ph (graph-tape-encoder-post-op-hook enc))
               (rb-fn (graph-tape-encoder-runtime-bufs-fn enc)) (rb (and rb-fn (rb-fn)))
               (tokb (if (and (vector? rb) (fx> (vector-length rb) 0)) (vector-ref rb 0) -1))
               (planb (if (and (vector? rb) (fx> (vector-length rb) 1)) (vector-ref rb 1) -1))
               (mtmp (if (and (vector? rb) (fx> (vector-length rb) 3)) (vector-ref rb 3) -1))
               (ooppb (if (and (vector? rb) (fx> (vector-length rb) 8)) (vector-ref rb 8) -1))
               ;; `inram_indcache_recurrent_key_and_save_flag_sound`: ALWAYS partition `ind-cache`
               ;; by `(save-recur-in?, gdn-readonly, last-plan-linear?)` so recurrent GDN speculative
               ;; readonly verify (`gdn-ro=1`) NEVER aliases onto commit (`gdn-ro=0`)!
               (save-r (if (gpu-program-wave-save-recur-in? prog) 1 0))
               (gdn-ro (:- (gpu-program-wave-gdn-readonly? prog) :fixnum))
               (lin?   (and (gpu-program-last-plan-linear? prog) #t)))
          (list tag B op-start op-end lm? akb fl-root fl-spec kmin u-cap comp? save-r gdn-ro lin?
                (and rw (car rw)) (and ph (car ph)) (graph-tape-rewriter-subtags enc)
                (if lm? (graph-tape-encoder-shortlist-buf-id enc) -1)
                (if lm? (graph-tape-encoder-shortlist-len enc) 0)
                (if lm? (graph-tape-shortlist-q4gpu-buf-id enc) -1)
                (if lm? (graph-tape-shortlist-q4gpu-len enc) 0)
                (if lm? (fp-lmhead-row-offset B) 0)
                (graph-tape-encoder-moe-verify-count enc) (graph-tape-encoder-moe-confine-buf-id enc)
                tokb planb mtmp ooppb bk-buf))))))

;; Tape-cached 1-CB All-Layer Grouped-GEMM (`AR-3`, `AR-9`, fused + split-GU!).
(def (%submit-grouped-gemm-1cb!
       (ctx : pre-wired-inram-strided-ctx) prog (enc : graph-tape-encoder)
       (stg : pre-wired-transient-staging)
       (gg : pre-wired-grouped-gemm-ctx) (lvec : :vector)
       (op-start : :fixnum) (op-end : :fixnum) (B : :fixnum) (pos0 : :fixnum)
       (lm? : :boolean) (akb : :fixnum) (p-redk : :fixnum) (bk-slot-buf : :fixnum)
       (lay-idx-fn : :procedure) (lay-gu-op-fn : :procedure) (lay-merge-lo-fn : :procedure)
       (lay-b-hm-fn : :procedure) (lay-b-ids-fn : :procedure) (lay-b-w-fn : :procedure)
       (lay-b-act-fn : :procedure) (lay-b-ym-fn : :procedure)
       (lay-H-fn : :procedure) (lay-ffe-fn : :procedure) (lay-E-fn : :procedure)
       (lay-K-fn : :procedure) (lay-act-fn : :procedure)) => :fixnum
  (let* ((m    (vector-length lvec))
         (sp?  (pre-wired-inram-strided-ctx-split-gu? ctx))
         (ckey (%ir-cache-key ctx prog enc 'gg B op-start op-end lm? akb +ir-q16-exact+ +ir-q16-exact+ 0 bk-slot-buf))
         (ht   (pre-wired-inram-strided-ctx-ind-cache ctx))
         (ent  (and ckey (hash-get ht ckey))))
    (let-values (((tape cur)
                  (if ent
                    (let ((u (vector-ref ent 0)))
                      (set! (graph-tape-encoder-cache-hits enc) (fx+ (graph-tape-encoder-cache-hits enc) 1))
                      (when (fx>= (vector-length ent) 5)
                        (let ((lnb (:- (vector-ref ent 4) :fixnum)))
                          (when (fx> lnb 0) (set! (graph-tape-encoder-last-lm-nb enc) lnb))))
                      (apply-tape-pos-patches! u (vector-ref ent 2) (vector-ref ent 3) pos0)
                      (when (graph-tape-oopp-compacted? enc)
                        (graph-tape-patch-oopp-kv-pos! enc u (vector-ref ent 2) (vector-ref ent 3)))
                      (values u (vector-ref ent 1)))
                    (let* ((_cm (set! (graph-tape-encoder-cache-misses enc)
                                      (fx+ (graph-tape-encoder-cache-misses enc) 1)))
                           (p-coal (pre-wired-grouped-gemm-ctx-pso-coal gg))
                           (p-gu-v (pre-wired-grouped-gemm-ctx-pso-gu-v gg))
                           (gu-tg-v (pre-wired-grouped-gemm-ctx-gu-tg-v gg))
                           (p-dn-v (pre-wired-grouped-gemm-ctx-pso-dn-v gg))
                           (su     (and sp? (:- (pre-wired-inram-strided-ctx-stg-up ctx) pre-wired-split-up-staging)))
                           (ts     (and sp? (:- (pre-wired-split-up-staging-ind-table su) expert-slab-split-ind-table)))
                           (tf     (and (not sp?) (:- (pre-wired-transient-staging-ind-table stg) expert-slab-ind-table)))
                           (gbufs  (if sp? (expert-slab-split-ind-table-e2addr-g-bufs ts) (expert-slab-ind-table-e2addr-gu-bufs tf)))
                           (ubufs  (and sp? (expert-slab-split-ind-table-e2addr-u-bufs ts)))
                           (dbufs  (if sp? (expert-slab-split-ind-table-e2addr-d-bufs ts) (expert-slab-ind-table-e2addr-dn-bufs tf)))
                           (h-wsrc (%h-dev (pre-wired-grouped-gemm-ctx-wave-src-buf gg)))
                           (h-bkt  (%h-dev (gpu-program-moe-buckets-buf prog)))
                           (h-ymp  (%h-dev (gpu-program-moe-tmp-buf prog)))
                           (h-bks  (%h-dev bk-slot-buf))
                           (h-sgu  (%h-dev (pre-wired-transient-staging-stage-gu-buf stg)))
                           (h-sup  (if sp? (%h-dev (pre-wired-split-up-staging-stage-up-buf su)) 0))
                           (h-sdn  (%h-dev (pre-wired-transient-staging-stage-dn-buf stg)))
                           (sgu-s  (:- (pre-wired-transient-staging-gu-stride stg) :fixnum))
                           (sup-s  (if sp? (:- (pre-wired-split-up-staging-up-stride su) :fixnum) 0))
                           (sdn-s  (:- (pre-wired-transient-staging-dn-stride stg) :fixnum))
                           (segs   '()) (tot-nd 1))
                      (let lp ((k 0) (cur-op op-start))
                        (if (fx>= k m)
                          (let-values (((tu8 nd _sr) (graph-tape-compile-or-patch-range! enc cur-op op-end B pos0 lm? akb)))
                            (set! segs (cons (vector 'seg tu8 nd) segs)) (set! tot-nd (fx+ tot-nd nd)))
                          (let* ((lay (vector-ref lvec k)) (gu-op (:- (lay-gu-op-fn lay) :fixnum)) (mlo (:- (lay-merge-lo-fn lay) :fixnum)))
                            (let-values (((tu8 nd _sr) (graph-tape-compile-or-patch-range! enc cur-op gu-op B pos0 #f akb)))
                              (set! segs (cons (vector 'gg lay) (cons (vector 'seg tu8 nd) segs)))
                              (set! tot-nd (fx+ tot-nd (fx+ nd 4))))
                            (lp (fx+ k 1) mlo))))
                      (let ((u (%ir-ensure-tape! ctx (fx+ tot-nd 16))) (c 1) (p0 '()) (p1 '()) (ok-t? (and ckey #t)))
                        (pack-gpu-dispatch-256b! u 0 +dev-disp-use-weights+ 0 0 0 0 0 0 0 '() '())
                        (for-each
                          (lambda (it)
                            (if (eq? (vector-ref it 0) 'seg)
                              (let ((su8 (vector-ref it 1)) (nd (vector-ref it 2)))
                                (when (fx> nd 0)
                                  (let ((boff (fx* c +dev-disp-bytes+)))
                                    (subu8vector-move! su8 0 (fx* nd +dev-disp-bytes+) u boff)
                                    (when ok-t?
                                      (let ((tpl (%find-seg-tpl enc su8)))
                                        (if tpl
                                          (let ((v0 (compiled-tape-template-pos0-offs (:- tpl compiled-tape-template)))
                                                (v1 (compiled-tape-template-pos0p1-offs (:- tpl compiled-tape-template))))
                                            (do ((j 0 (fx+ j 1))) ((fx>= j (u32vector-length v0))) (set! p0 (cons (fx+ boff (u32vector-ref v0 j)) p0)))
                                            (do ((j 0 (fx+ j 1))) ((fx>= j (u32vector-length v1))) (set! p1 (cons (fx+ boff (u32vector-ref v1 j)) p1))))
                                          (set! ok-t? #f))))
                                    (set! c (fx+ c nd)))))
                              (let* ((lay (vector-ref it 1)) (li (:- (lay-idx-fn lay) :fixnum))
                                     (H (:- (lay-H-fn lay) :fixnum)) (ff-e (:- (lay-ffe-fn lay) :fixnum))
                                     (E (:- (lay-E-fn lay) :fixnum)) (K (:- (lay-K-fn lay) :fixnum)) (act (:- (lay-act-fn lay) :fixnum))
                                     (wsrc-off (fx* li (fx* +ir-wgg-max-exp+ 4)))
                                     (h-ids (%h-dev (:- (lay-b-ids-fn lay) :fixnum))) (h-tw (%h-dev (:- (lay-b-w-fn lay) :fixnum)))
                                     (h-hm (%h-dev (:- (lay-b-hm-fn lay) :fixnum))) (h-ma (%h-dev (:- (lay-b-act-fn lay) :fixnum)))
                                     (h-ym (%h-dev (:- (lay-b-ym-fn lay) :fixnum)))
                                     (h-e2g (%h-dev (s32vector-ref gbufs li))) (h-e2d (%h-dev (s32vector-ref dbufs li))))
                                (pack-gpu-dispatch-256b! u c +dev-disp-tg+ p-coal 1 1 1 128 1 1
                                  (list (list 0 h-ids) (list 1 h-tw) (list 2 h-wsrc wsrc-off) (list 3 h-bkt) (list 4 h-bks 0))
                                  (list (list 5 B) (list 6 K) (list 7 E) (list 8 ff-e) (list 9 H) (list 10 1)))
                                (if sp?
                                  (pack-gpu-dispatch-256b! u (fx+ c 1) +dev-disp-indirect+ (s32vector-ref p-gu-v li) 0 0 0 (s32vector-ref gu-tg-v li) 1 1
                                    (list (list 0 h-e2g) (list 1 (%h-dev (s32vector-ref ubufs li))) (list 2 h-sgu) (list 3 h-sup)
                                          (list 4 h-wsrc wsrc-off) (list 5 h-hm) (list 6 h-bkt) (list 7 h-ma))
                                    (list (list 8 H) (list 9 ff-e) (list 10 K) (list 11 act) (list 12 sgu-s) (list 13 sup-s))
                                    h-bkt +ir-indir-gu-a-off+)
                                  (pack-gpu-dispatch-256b! u (fx+ c 1) +dev-disp-indirect+ (s32vector-ref p-gu-v li) 0 0 0 (s32vector-ref gu-tg-v li) 1 1
                                    (list (list 0 h-e2g) (list 1 h-sgu) (list 2 h-wsrc wsrc-off) (list 3 h-hm) (list 4 h-bkt) (list 5 h-ma))
                                    (list (list 6 H) (list 7 ff-e) (list 8 K) (list 9 act) (list 10 sgu-s))
                                    h-bkt +ir-indir-gu-a-off+))
                                (pack-gpu-dispatch-256b! u (fx+ c 2) +dev-disp-indirect+ (s32vector-ref p-dn-v li) 0 0 0 128 1 1
                                  (list (list 0 h-e2d) (list 1 h-sdn) (list 2 h-wsrc wsrc-off) (list 3 h-ma) (list 4 h-bkt) (list 5 h-ymp))
                                  (list (list 6 H) (list 7 ff-e) (list 8 K) (list 9 sdn-s))
                                  h-bkt +ir-indir-dn-a-off+)
                                (pack-gpu-dispatch-256b! u (fx+ c 3) +dev-disp-tg+ p-redk (%ceil-div H 256) B 1 256 1 1
                                  (list (list 0 h-ymp) (list 1 h-tw) (list 2 h-bks 0) (list 3 h-ym))
                                  (list (list 4 H) (list 5 K)))
                                (set! c (fx+ c 4)))))
                          (reverse segs))
                        (if (and ok-t? ckey)
                          (let* ((uc  (make-u8vector (fx* (fx+ c 16) +dev-disp-bytes+) 0))
                                 (p0v (list->u32vector (reverse p0)))
                                 (p1v (list->u32vector (reverse p1))))
                            (subu8vector-move! u 0 (fx* c +dev-disp-bytes+) uc 0)
                            (when (or (not (graph-tape-oopp-compacted? enc))
                                      (graph-tape-patch-oopp-kv-pos! enc uc p0v p1v))
                              (hash-put! ht ckey (vector uc c p0v p1v (graph-tape-encoder-last-lm-nb enc))))
                            (values uc c))
                          (values u c)))))))
      (set! (pre-wired-grouped-gemm-ctx-waves-count gg) (fx+ (pre-wired-grouped-gemm-ctx-waves-count gg) m))
      (if (fx>= B (:- (.@ WavefrontInRamStridedPolicy. min-prefill-1cb-batch) :fixnum))
        (set! (pre-wired-inram-strided-ctx-prefill-1cb ctx) (fx+ (pre-wired-inram-strided-ctx-prefill-1cb ctx) 1))
        (set! (pre-wired-inram-strided-ctx-verify-gg-1cb ctx) (fx+ (pre-wired-inram-strided-ctx-verify-gg-1cb ctx) 1)))
      (gpu-prog-submit-tape! prog tape cur
        (inram-recurrent-save-flag (and (gpu-program-wave-save-recur-in? prog) #t) op-end (gpu-prog-op-count prog))))))

;; Pure CPU-only 1-CB Indirect MoE tape compile/lookup (`ZERO` GPU submits, `ZERO` KV mutations):
;; shared by live `%submit-indirect-1cb!` and CPU-only `` `pre-wired-inram-strided-prewarm-ind-cache!`.
(def (%compile-or-lookup-indirect-1cb!
       (ctx : pre-wired-inram-strided-ctx) prog (enc : graph-tape-encoder)
       (stg : pre-wired-transient-staging) (lvec : :vector)
       (op-start : :fixnum) (op-end : :fixnum) (B : :fixnum) (pos0 : :fixnum)
       (lm? : :boolean) (akb : :fixnum)
       (fl-root : :fixnum) (fl-spec : :fixnum) (kmin : :fixnum)
       (lay-idx-fn : :procedure) (lay-gu-op-fn : :procedure) (lay-merge-lo-fn : :procedure)
       (lay-b-hm-fn : :procedure) (lay-b-ids-fn : :procedure) (lay-b-w-fn : :procedure)
       (lay-b-act-fn : :procedure) (lay-b-ym-fn : :procedure)
       (lay-H-fn : :procedure) (lay-ffe-fn : :procedure) (lay-E-fn : :procedure)
       (lay-K-fn : :procedure) (lay-act-fn : :procedure)
       (allow-coal? : :boolean := #t)
       (u-cap : :fixnum := 0)
       (ext-nd : :fixnum := 0))
  (let* ((m      (vector-length lvec))
         (sp?    (pre-wired-inram-strided-ctx-split-gu? ctx))
         (su     (and sp? (:- (pre-wired-inram-strided-ctx-stg-up ctx) pre-wired-split-up-staging)))
         (ts     (and sp? (:- (pre-wired-split-up-staging-ind-table su) expert-slab-split-ind-table)))
         (tf     (and (not sp?) (:- (pre-wired-transient-staging-ind-table stg) expert-slab-ind-table)))
         (ckey   (and (fx<= ext-nd 16) (%ir-cache-key ctx prog enc (if allow-coal? 'ind-coal 'ind) B op-start op-end lm? akb fl-root fl-spec kmin -1 u-cap)))
         (ht     (pre-wired-inram-strided-ctx-ind-cache ctx))
         (ent    (and ckey (hash-get ht ckey))))
    (if ent
      (let ((u (vector-ref ent 0)))
        (set! (graph-tape-encoder-cache-hits enc) (fx+ (graph-tape-encoder-cache-hits enc) 1))
        (when (fx>= (vector-length ent) 5)
          (let ((lnb (:- (vector-ref ent 4) :fixnum)))
            (when (fx> lnb 0) (set! (graph-tape-encoder-last-lm-nb enc) lnb))))
        (apply-tape-pos-patches! u (vector-ref ent 2) (vector-ref ent 3) pos0)
        (when (graph-tape-oopp-compacted? enc)
          (graph-tape-patch-oopp-kv-pos! enc u (vector-ref ent 2) (vector-ref ent 3)))
        (values u (vector-ref ent 1)))
      (let* ((_cm (set! (graph-tape-encoder-cache-misses enc)
                        (fx+ (graph-tape-encoder-cache-misses enc) 1)))
             (p-gu-v (if sp? (expert-slab-split-ind-table-pso-gu-ind-v ts) (expert-slab-ind-table-pso-gu-ind-v tf)))
             (p-dn-v (if sp? (expert-slab-split-ind-table-pso-dn-ind-v ts) (expert-slab-ind-table-pso-dn-ind-v tf)))
             (gbufs  (if sp? (expert-slab-split-ind-table-e2addr-g-bufs ts) (expert-slab-ind-table-e2addr-gu-bufs tf)))
             (ubufs  (and sp? (expert-slab-split-ind-table-e2addr-u-bufs ts)))
             (dbufs  (if sp? (expert-slab-split-ind-table-e2addr-d-bufs ts) (expert-slab-ind-table-e2addr-dn-bufs tf)))
             (wbufs  (if sp? (expert-slab-split-ind-table-eff-w-bufs ts) (expert-slab-ind-table-eff-w-bufs tf)))
             (h-mf   (%h-dev (if sp? (expert-slab-split-ind-table-miss-flag-buf ts) (expert-slab-ind-table-miss-flag-buf tf))))
             (lay0   (vector-ref lvec 0))
             (coal   (and allow-coal? (not sp?) (expert-slab-ind-table-coal-st tf)))
             (coal?  (and allow-coal? (not sp?) (fx>= B 2)
                          (expert-slab-coal-ind-admissible?
                            coal B (:- (lay-H-fn lay0) :fixnum) (:- (lay-K-fn lay0) :fixnum))))
             (mnd    (if coal? 6 2))
             (segs   '()) (tot-nd 1))
        (let lp ((k 0) (cur-op op-start))
          (if (fx>= k m)
            (let-values (((tu8 nd _sr) (graph-tape-compile-or-patch-range! enc cur-op op-end B pos0 lm? akb)))
              (set! segs (cons (vector 'seg tu8 nd) segs)) (set! tot-nd (fx+ tot-nd nd)))
            (let* ((lay (vector-ref lvec k)) (gu-op (:- (lay-gu-op-fn lay) :fixnum)) (mlo (:- (lay-merge-lo-fn lay) :fixnum)))
              (let-values (((tu8 nd _sr) (graph-tape-compile-or-patch-range! enc cur-op gu-op B pos0 #f akb)))
                (set! segs (cons (vector 'moe lay) (cons (vector 'seg tu8 nd) segs)))
                (set! tot-nd (fx+ tot-nd (fx+ nd mnd))))
              (lp (fx+ k 1) mlo))))
        (let ((u (%ir-ensure-tape! ctx (fx+ tot-nd 16)))
              (dnodes (make-vector (fx+ tot-nd 16) #f))
              (cur 1) (p0 '()) (p1 '()) (ok-t? (and ckey #t)))
          (pack-gpu-dispatch-256b! u 0 +dev-disp-use-weights+ 0 0 0 0 0 0 0 '() '())
          (vector-set! dnodes 0 (make-dag-node '() '() #t))
          (for-each
            (lambda (it)
              (if (eq? (vector-ref it 0) 'seg)
                (let ((su8 (vector-ref it 1)) (nd (vector-ref it 2)))
                  (when (fx> nd 0)
                    (let ((boff (fx* cur +dev-disp-bytes+))
                          (snv  (graph-tape-dag-lookup su8)))
                      (subu8vector-move! su8 0 (fx* nd +dev-disp-bytes+) u boff)
                      (do ((j 0 (fx+ j 1))) ((fx>= j nd))
                        (vector-set! dnodes (fx+ cur j)
                          (if (and (vector? snv) (fx< j (vector-length snv)))
                            (vector-ref snv j)
                            (dag-extract-conservative-node su8 j))))
                      (when ok-t?
                        (let ((tpl (%find-seg-tpl enc su8)))
                          (if tpl
                            (let ((v0 (compiled-tape-template-pos0-offs (:- tpl compiled-tape-template)))
                                  (v1 (compiled-tape-template-pos0p1-offs (:- tpl compiled-tape-template))))
                              (do ((j 0 (fx+ j 1))) ((fx>= j (u32vector-length v0))) (set! p0 (cons (fx+ boff (u32vector-ref v0 j)) p0)))
                              (do ((j 0 (fx+ j 1))) ((fx>= j (u32vector-length v1))) (set! p1 (cons (fx+ boff (u32vector-ref v1 j)) p1))))
                            (set! ok-t? #f))))
                      (set! cur (fx+ cur nd)))))
                (let* ((lay (vector-ref it 1)) (li (:- (lay-idx-fn lay) :fixnum))
                       (H (:- (lay-H-fn lay) :fixnum)) (ff-e (:- (lay-ffe-fn lay) :fixnum))
                       (E (:- (lay-E-fn lay) :fixnum)) (K (:- (lay-K-fn lay) :fixnum)) (act (:- (lay-act-fn lay) :fixnum))
                       (ek  (if (and (fx> kmin 0) (fx<= kmin K)) kmin K))
                       (mpk (fxior (fxarithmetic-shift-left li 16) (fxior (fxarithmetic-shift-left (fxand ek 255) 8) (fxand act 255))))
                       (h-hm  (%h-dev (:- (lay-b-hm-fn lay) :fixnum)))
                       (h-ids (%h-dev (:- (lay-b-ids-fn lay) :fixnum)))
                       (h-tw  (%h-dev (:- (lay-b-w-fn lay) :fixnum)))
                       (h-ma  (%h-dev (:- (lay-b-act-fn lay) :fixnum)))
                       (h-ym  (%h-dev (:- (lay-b-ym-fn lay) :fixnum)))
                       (h-wb  (%h-dev (s32vector-ref wbufs li))))
                  (cond
                    (coal?
                     (let* ((cs   (:- coal expert-slab-coal-ind-state))
                            (h-cm (%h-dev (expert-slab-coal-ind-state-coal-meta-buf cs)))
                            (h-bv (%h-dev (expert-slab-coal-ind-state-bk-valid-buf cs)))
                            (h-yp (%h-dev (expert-slab-coal-ind-state-ym-tmp-buf cs)))
                            (c0   cur))
                       (set! cur
                         (expert-slab-coal-ind-pack-layer!
                           cs u cur li B H ff-e E K act ek
                           fl-root fl-spec
                           (s32vector-ref gbufs li) (s32vector-ref dbufs li) (s32vector-ref wbufs li) h-mf
                           (:- (lay-b-hm-fn lay) :fixnum) (:- (lay-b-ids-fn lay) :fixnum)
                           (:- (lay-b-w-fn lay) :fixnum) (:- (lay-b-act-fn lay) :fixnum) (:- (lay-b-ym-fn lay) :fixnum)
                           u-cap))
                       ;; Exact Lean-verified 3-value region DAG descriptors for Dual-Bucket Coalesced MoE:
                       ;;   0: coalesce   (reads ids, tw; writes wbuf, bv, cm, mf)
                       ;;   1: COLD_GU    (reads cm, hm;  writes (ma, 'cold))
                       ;;   2: HOT_GU     (reads cm, hm;  writes (ma, 'hot))   <- concurrent with COLD_GU!
                       ;;   3: COLD_DN    (reads cm, (ma, 'cold); writes (yp, 'cold))
                       ;;   4: HOT_DN     (reads cm, (ma, 'hot);  writes (yp, 'hot)) <- concurrent with COLD_DN!
                       ;;   5: reduce_k   (reads (yp, 'all), wbuf, bv; writes ym)
                       (vector-set! dnodes c0
                         (make-dag-node (list (make-dag-access h-ids 'all) (make-dag-access h-tw 'all))
                                        (list (make-dag-access h-wb 'all) (make-dag-access h-bv 'all)
                                              (make-dag-access h-cm 'all) (make-dag-access h-mf 'all)) #f))
                       (vector-set! dnodes (fx+ c0 1)
                         (make-dag-node (list (make-dag-access h-cm 'all) (make-dag-access h-hm 'all))
                                        (list (make-dag-access h-ma 'cold)) #f))
                       (vector-set! dnodes (fx+ c0 2)
                         (make-dag-node (list (make-dag-access h-cm 'all) (make-dag-access h-hm 'all))
                                        (list (make-dag-access h-ma 'hot)) #f))
                       (vector-set! dnodes (fx+ c0 3)
                         (make-dag-node (list (make-dag-access h-cm 'all) (make-dag-access h-ma 'cold))
                                        (list (make-dag-access h-yp 'cold)) #f))
                       (vector-set! dnodes (fx+ c0 4)
                         (make-dag-node (list (make-dag-access h-cm 'all) (make-dag-access h-ma 'hot))
                                        (list (make-dag-access h-yp 'hot)) #f))
                       (vector-set! dnodes (fx+ c0 5)
                         (make-dag-node (list (make-dag-access h-yp 'all) (make-dag-access h-wb 'all) (make-dag-access h-bv 'all))
                                        (list (make-dag-access h-ym 'all)) #f))))
                    (sp?
                     (pack-gpu-dispatch-256b! u cur +dev-disp-tg+ (s32vector-ref p-gu-v li) (%ceil-div ff-e 4) (fx* B K) 1 64 1 1
                       (list (list 0 (%h-dev (s32vector-ref gbufs li))) (list 1 (%h-dev (s32vector-ref ubufs li)))
                             (list 2 h-ids) (list 3 h-tw)
                             (list 4 h-hm) (list 5 h-ma)
                             (list 6 h-wb) (list 7 h-mf))
                       (list (list 8 H) (list 9 ff-e) (list 10 E) (list 11 K) (list 12 fl-root) (list 13 fl-spec) (list 14 mpk)))
                     (pack-gpu-dispatch-256b! u (fx+ cur 1) +dev-disp-tg+ (s32vector-ref p-dn-v li) (%ceil-div H 4) B 1 256 1 1
                       (list (list 0 (%h-dev (s32vector-ref dbufs li))) (list 1 h-ids)
                             (list 2 h-ma) (list 3 h-wb)
                             (list 4 h-ym) (list 5 h-mf))
                       (list (list 6 H) (list 7 ff-e) (list 8 E) (list 9 K)))
                     (vector-set! dnodes cur
                       (make-dag-node (list (make-dag-access h-ids 'all) (make-dag-access h-tw 'all) (make-dag-access h-hm 'all))
                                      (list (make-dag-access h-ma 'all) (make-dag-access h-wb 'all) (make-dag-access h-mf 'all)) #f))
                     (vector-set! dnodes (fx+ cur 1)
                       (make-dag-node (list (make-dag-access h-ids 'all) (make-dag-access h-ma 'all) (make-dag-access h-wb 'all))
                                      (list (make-dag-access h-ym 'all) (make-dag-access h-mf 'all)) #f))
                     (set! cur (fx+ cur 2)))
                    (else
                     (pack-gpu-dispatch-256b! u cur +dev-disp-tg+ (s32vector-ref p-gu-v li) (%ceil-div ff-e 4) (fx* B K) 1 64 1 1
                       (list (list 0 (%h-dev (s32vector-ref gbufs li))) (list 1 h-ids)
                             (list 2 h-tw) (list 3 h-hm)
                             (list 4 h-ma) (list 5 h-wb) (list 6 h-mf))
                       (list (list 7 H) (list 8 ff-e) (list 9 E) (list 10 K) (list 11 fl-root) (list 12 fl-spec) (list 13 mpk)))
                     (pack-gpu-dispatch-256b! u (fx+ cur 1) +dev-disp-tg+ (s32vector-ref p-dn-v li) (%ceil-div H 4) B 1 256 1 1
                       (list (list 0 (%h-dev (s32vector-ref dbufs li))) (list 1 h-ids)
                             (list 2 h-ma) (list 3 h-wb)
                             (list 4 h-ym) (list 5 h-mf))
                       (list (list 6 H) (list 7 ff-e) (list 8 E) (list 9 K)))
                     (vector-set! dnodes cur
                       (make-dag-node (list (make-dag-access h-ids 'all) (make-dag-access h-tw 'all) (make-dag-access h-hm 'all))
                                      (list (make-dag-access h-ma 'all) (make-dag-access h-wb 'all) (make-dag-access h-mf 'all)) #f))
                     (vector-set! dnodes (fx+ cur 1)
                       (make-dag-node (list (make-dag-access h-ids 'all) (make-dag-access h-ma 'all) (make-dag-access h-wb 'all))
                                      (list (make-dag-access h-ym 'all) (make-dag-access h-mf 'all)) #f))
                     (set! cur (fx+ cur 2)))))))
            (reverse segs))
          (if (and ok-t? ckey)
            (let* ((p0v0 (list->u32vector (reverse p0)))
                   (p1v0 (list->u32vector (reverse p1)))
                   (dag? (wavefront-inram-concurrent-dag-enabled?)))
              (if dag?
                (let* ((nv  (make-vector cur #f))
                       (par (lambda (fn items)
                              (let* ((v   (list->vector items))
                                     (ln  (vector-length v))
                                     (out (make-vector ln #f)))
                                (default-ws-pool-for-each-range! 4 ln
                                  (lambda (_wid _scratch lo hi)
                                    (do ((i lo (fx+ i 1))) ((fx>= i hi))
                                      (vector-set! out i (fn (vector-ref v i))))))
                                (vector->list out)))))
                  (do ((k 0 (fx+ k 1))) ((fx>= k cur))
                    (vector-set! nv k (or (vector-ref dnodes k) (dag-extract-conservative-node u k))))
                  (let-values (((du8 dnd dp0 dp1 nbars nsav)
                                (dag-compile-segmented-concurrent-tape! u nv p0v0 p1v0 par)))
                    (let ((uc (make-u8vector (fx* (fx+ dnd 16) +dev-disp-bytes+) 0)))
                      (subu8vector-move! du8 0 (fx* dnd +dev-disp-bytes+) uc 0)
                      (set! (pre-wired-inram-strided-ctx-dag-tapes ctx)
                        (fx+ (pre-wired-inram-strided-ctx-dag-tapes ctx) 1))
                      (set! (pre-wired-inram-strided-ctx-dag-bars-emit ctx)
                        (fx+ (pre-wired-inram-strided-ctx-dag-bars-emit ctx) nbars))
                      (set! (pre-wired-inram-strided-ctx-dag-bars-saved ctx)
                        (fx+ (pre-wired-inram-strided-ctx-dag-bars-saved ctx) nsav))
                      (when (or (not (graph-tape-oopp-compacted? enc))
                                (graph-tape-patch-oopp-kv-pos! enc uc dp0 dp1))
                        (hash-put! ht ckey (vector uc dnd dp0 dp1 (graph-tape-encoder-last-lm-nb enc))))
                      (values uc dnd))))
                (let ((uc (make-u8vector (fx* (fx+ cur 16) +dev-disp-bytes+) 0)))
                  (subu8vector-move! u 0 (fx* cur +dev-disp-bytes+) uc 0)
                  (when (or (not (graph-tape-oopp-compacted? enc))
                            (graph-tape-patch-oopp-kv-pos! enc uc p0v0 p1v0))
                    (hash-put! ht ckey (vector uc cur p0v0 p1v0 (graph-tape-encoder-last-lm-nb enc))))
                  (values uc cur))))
            (values u cur)))))))

;; Pure CPU-only `ind-cache` closure (`ZERO` GPU submits, `ZERO` mmap page faults, `ZERO` KV mutation):
;; populates 1-CB indirect/coalesced templates across active decode & verify widths and horizons
;; so Turn-1 starts at ~100% hit rate without paying cold GPU warm-step stalls inside ``.
(def (pre-wired-inram-strided-prewarm-ind-cache!
       ctx prog (enc : graph-tape-encoder) stg (lvec : :vector)
       (op-start : :fixnum) (op-end : :fixnum)
       (widths : :list) (pos-list : :list) (akb : :fixnum)
       (lay-idx-fn : :procedure) (lay-gu-op-fn : :procedure) (lay-merge-lo-fn : :procedure)
       (lay-b-hm-fn : :procedure) (lay-b-ids-fn : :procedure) (lay-b-w-fn : :procedure)
       (lay-b-act-fn : :procedure) (lay-b-ym-fn : :procedure)
       (lay-H-fn : :procedure) (lay-ffe-fn : :procedure) (lay-E-fn : :procedure)
       (lay-K-fn : :procedure) (lay-act-fn : :procedure)
       lm?: (lm? : :boolean := #t)
       certs-opt: (certs-opt #f)) => :fixnum
  (if (or (not (pre-wired-inram-strided-ctx? ctx))
          (pre-wired-inram-strided-ctx-closed? (:- ctx pre-wired-inram-strided-ctx))
          (fx<= (vector-length lvec) 0))
    0
    (let* ((c    (:- ctx pre-wired-inram-strided-ctx))
           (s    (:- stg pre-wired-transient-staging))
           (sp?  (pre-wired-inram-strided-ctx-split-gu? c))
           (lay0 (vector-ref lvec 0))
           (H    (:- (lay-H-fn lay0) :fixnum))
           (E0   (:- (lay-E-fn lay0) :fixnum))
           (K    (:- (lay-K-fn lay0) :fixnum))
           (tf   (and (not sp?) (:- (pre-wired-transient-staging-ind-table s) expert-slab-ind-table)))
           (n    0))
      (for-each
        (lambda (pos0)
          (for-each
            (lambda (B)
              (when (and (fx>= B 1) (fx<= B 16))
                (let* ((coal? (and (not sp?) tf
                                   (expert-slab-coal-ind-admissible? (expert-slab-ind-table-coal-st tf) B H K)))
                       (certs (cond
                                ((pair? certs-opt) certs-opt)
                                ((or (not lm?) (fx= B 1)) '(zero-ulp-exact))
                                (else '(zero-ulp-exact argmax-invariant bounded-kl)))))
                  (for-each
                    (lambda (ck)
                      (let-values (((fl-root fl-spec wu?)
                                    (wavefront-inram-asymmetric-row-floors
                                      #t ck B
                                      (cond ((eq? ck 'bounded-kl) 39322)
                                            ((eq? ck 'argmax-invariant) 52431)
                                            (else +ir-q16-exact+)))))
                        (let* ((kmin     (if (fx>= fl-spec 65536) K (ect-moe-shannon-k-min K fl-spec)))
                               (base-pct (wavefront-inram-effective-union-cap-pct))
                               (ck-rank  (cond ((eq? ck 'zero-ulp-exact) 2) ((eq? ck 'argmax-invariant) 1) (else 0)))
                               (u-cap-hi (wavefront-inram-speculative-union-cap #t wu? fl-spec B K E0
                                           (wavefront-inram-mi-preserving-union-cap-pct B ck-rank #f 0 base-pct)))
                               (u-cap-md (wavefront-inram-speculative-union-cap #t wu? fl-spec B K E0
                                           (wavefront-inram-mi-preserving-union-cap-pct B ck-rank #t 2000 base-pct)))
                               (u-cap-lo (wavefront-inram-speculative-union-cap #t wu? fl-spec B K E0
                                           (wavefront-inram-mi-preserving-union-cap-pct B ck-rank #t 500 base-pct)))
                               (u-caps   (let* ((a (list u-cap-hi))
                                                (b (if (memv u-cap-md a) a (cons u-cap-md a))))
                                           (if (memv u-cap-lo b) b (cons u-cap-lo b))))
                               (use-coal-b? (and (not sp?) coal?
                                                 (if wu?
                                                   (and (fx>= B 2) (fx<= B 16))
                                                   (wavefront-inram-zero-ulp-coal-ind-admissible? coal? B 2)))))
                          (for-each
                            (lambda (u-cap)
                              (%compile-or-lookup-indirect-1cb!
                                c prog enc s lvec op-start op-end B pos0 lm? akb
                                fl-root fl-spec kmin
                                lay-idx-fn lay-gu-op-fn lay-merge-lo-fn
                                lay-b-hm-fn lay-b-ids-fn lay-b-w-fn lay-b-act-fn lay-b-ym-fn
                                lay-H-fn lay-ffe-fn lay-E-fn lay-K-fn lay-act-fn
                                use-coal-b? u-cap 0)
                              (set! n (fx+ n 1)))
                            u-caps))))
                    certs))))
            widths))
        pos-list)
      n)))

;; 1-CB Zero-Miss Cached Indirect MoE for `B = 1..16` (SB-17 certificate-aware Wave-Union + Free-Ride!).
(def (%submit-indirect-1cb!
       (ctx : pre-wired-inram-strided-ctx) prog (enc : graph-tape-encoder)
       (stg : pre-wired-transient-staging) (lvec : :vector)
       (op-start : :fixnum) (op-end : :fixnum) (B : :fixnum) (pos0 : :fixnum)
       (lm? : :boolean) (akb : :fixnum)
       (fl-root : :fixnum) (fl-spec : :fixnum) (kmin : :fixnum)
       (lay-idx-fn : :procedure) (lay-gu-op-fn : :procedure) (lay-merge-lo-fn : :procedure)
       (lay-b-hm-fn : :procedure) (lay-b-ids-fn : :procedure) (lay-b-w-fn : :procedure)
       (lay-b-act-fn : :procedure) (lay-b-ym-fn : :procedure)
       (lay-H-fn : :procedure) (lay-ffe-fn : :procedure) (lay-E-fn : :procedure)
       (lay-K-fn : :procedure) (lay-act-fn : :procedure)
       (allow-coal? : :boolean := #t)
       (u-cap : :fixnum := 0)) => :fixnum
  (let* ((sp?    (pre-wired-inram-strided-ctx-split-gu? ctx))
         (su     (and sp? (:- (pre-wired-inram-strided-ctx-stg-up ctx) pre-wired-split-up-staging)))
         (ts     (and sp? (:- (pre-wired-split-up-staging-ind-table su) expert-slab-split-ind-table)))
         (tf     (and (not sp?) (:- (pre-wired-transient-staging-ind-table stg) expert-slab-ind-table)))
         (tb     (and (fx>= B 1) (fx<= B 4) (current-fused-lmhead-tail-tape)))
         (tpair  (and (vector? tb) (not (vector-ref tb 2)) (cons (vector-ref tb 0) (vector-ref tb 1))))
         (ext-nd (if (pair? tpair) (:- (cdr tpair) :fixnum) 0)))
    (let-values (((tape base-nd)
                  (%compile-or-lookup-indirect-1cb!
                    ctx prog enc stg lvec op-start op-end B pos0 lm? akb
                    fl-root fl-spec kmin
                    lay-idx-fn lay-gu-op-fn lay-merge-lo-fn
                    lay-b-hm-fn lay-b-ids-fn lay-b-w-fn lay-b-act-fn lay-b-ym-fn
                    lay-H-fn lay-ffe-fn lay-E-fn lay-K-fn lay-act-fn
                    allow-coal? u-cap ext-nd)))
      (when (fx> ext-nd 0)
        (subu8vector-move! (car tpair) 0 (fx* ext-nd +dev-disp-bytes+) tape (fx* base-nd +dev-disp-bytes+))
        (vector-set! tb 2 #t))
      (if sp?
        (set! (expert-slab-split-ind-table-fast-1cb-hits ts) (fx+ (expert-slab-split-ind-table-fast-1cb-hits ts) 1))
        (set! (expert-slab-ind-table-fast-1cb-hits tf) (fx+ (expert-slab-ind-table-fast-1cb-hits tf) 1)))
      (set! (pre-wired-inram-strided-ctx-decode-1cb ctx) (fx+ (pre-wired-inram-strided-ctx-decode-1cb ctx) 1))
      (gpu-prog-submit-tape! prog tape (fx+ base-nd ext-nd)
        (inram-recurrent-save-flag (and (gpu-program-wave-save-recur-in? prog) #t) op-end (gpu-prog-op-count prog))))))

(def (%gg-layer-ready? (gg : pre-wired-grouped-gemm-ctx) (li : :fixnum)) => :boolean
  (and (fx>= li 0) (fx< li (pre-wired-grouped-gemm-ctx-n-layers gg))
       (fx>= (s32vector-ref (pre-wired-grouped-gemm-ctx-pso-gu-v gg) li) 0)
       (fx>= (s32vector-ref (pre-wired-grouped-gemm-ctx-pso-dn-v gg) li) 0)))

(def (%gg-all-layers-ready? (gg : pre-wired-grouped-gemm-ctx) (lvec : :vector) (lay-idx-fn : :procedure)) => :boolean
  (let ((m (vector-length lvec)))
    (let lp ((k 0))
      (or (fx>= k m)
          (and (%gg-layer-ready? gg (:- (lay-idx-fn (vector-ref lvec k)) :fixnum))
               (lp (fx+ k 1)))))))

;; Unified 1-CB entry point for ALL `B >= 1` on In-RAM Zero-Copy Strided MoE (`SB-17` cert-aware!).
(def (pre-wired-inram-strided-submit-1cb!
       ctx prog (enc : graph-tape-encoder) stg gg-ctx (lvec : :vector)
       (op-start : :fixnum) (op-end : :fixnum) (B : :fixnum) (pos0 : :fixnum)
       (lm? : :boolean) (akb : :fixnum) (p-redk : :fixnum)
       (ensure-bk-buf! : :procedure) (get-bk-buf : :procedure)
       (lay-idx-fn : :procedure) (lay-gu-op-fn : :procedure) (lay-merge-lo-fn : :procedure)
       (lay-b-hm-fn : :procedure) (lay-b-ids-fn : :procedure) (lay-b-w-fn : :procedure)
       (lay-b-act-fn : :procedure) (lay-b-ym-fn : :procedure)
       (lay-H-fn : :procedure) (lay-ffe-fn : :procedure) (lay-E-fn : :procedure)
       (lay-K-fn : :procedure) (lay-act-fn : :procedure)
       (res-floor-q16 : :fixnum := +ir-q16-exact+)
       (live-h-mbits : :fixnum := -1))
  (if (or (not (pre-wired-inram-strided-ctx? ctx))
          (pre-wired-inram-strided-ctx-closed? (:- ctx pre-wired-inram-strided-ctx)))
    #f
    (let* ((c      (:- ctx pre-wired-inram-strided-ctx))
           (s      (:- stg pre-wired-transient-staging))
           (gg     (:- gg-ctx pre-wired-grouped-gemm-ctx))
           (sp?    (pre-wired-inram-strided-ctx-split-gu? c))
           (lay0   (vector-ref lvec 0))
           (H      (:- (lay-H-fn lay0) :fixnum))
           (E0     (:- (lay-E-fn lay0) :fixnum))
           (K      (:- (lay-K-fn lay0) :fixnum))
           (need-b (* B K H 4))
           (raw-rk (cond ((fx>= res-floor-q16 65536) 2)
                         ((fx>= res-floor-q16 52429) 1)
                         (else 0)))
           (eff-rk (inram-prefill-effective-cert-rank lm? op-end (gpu-prog-op-count prog) raw-rk))
           (eff-fl (if (fx>= eff-rk 2) +ir-q16-exact+ res-floor-q16))
           (ck     (cond ((fx>= eff-rk 2) 'zero-ulp-exact)
                         ((fx= eff-rk 1)  'argmax-invariant)
                         (else 'bounded-kl)))
           (tf     (and (not sp?) (:- (pre-wired-transient-staging-ind-table s) expert-slab-ind-table)))
           (coal?  (and (not sp?) tf
                        (expert-slab-coal-ind-admissible? (expert-slab-ind-table-coal-st tf) B H K))))
      ;; Asymmetric Root-Exact + Speculative Wave-Union (`AsymmetricRootExactWaveUnionSafety.lean`):
      ;; keeps `B=1` AND Row 0 of every `B>=2` wave strictly 0-ULP exact (`fl-root = 65536`),
      ;; seeding all `K` exact experts for Zero-DRAM Free-Ride Mass Recovery on speculative rows
      ;; `1..B-1` under `BoundedKl` (`fl-spec = 39322`, `wu? = #t`), while enforcing `65536/65536`
      ;; across all rows under `ZeroUlpExact` (margin snaps & protected spans).
      (let-values (((fl-root fl-spec wu?)
                    (wavefront-inram-asymmetric-row-floors #t ck B eff-fl)))
        (let* ((kmin   (if (fx>= fl-spec 65536) K (ect-moe-shannon-k-min K fl-spec)))
               (ck-rk  (cond ((eq? ck 'zero-ulp-exact) 2) ((eq? ck 'argmax-invariant) 1) (else 0)))
               (ad-pct (wavefront-inram-mi-preserving-union-cap-pct
                         B ck-rk (fx>= live-h-mbits 0) (fxmax 0 live-h-mbits)
                         (wavefront-inram-effective-union-cap-pct)))
               (u-cap  (wavefront-inram-speculative-union-cap
                         #t wu? fl-spec B K E0 ad-pct))
               (min-gb (wavefront-inram-coal-aware-min-verify-gg-batch
                         coal? wu? E0 K (:- (.@ WavefrontInRamStridedPolicy. min-verify-grouped-gemm-batch) :fixnum)))
               (use-coal-b? (and (not sp?) coal?
                                 (if wu?
                                   (and (fx>= B 2) (fx<= B 16))
                                   (wavefront-inram-zero-ulp-coal-ind-admissible? coal? B 2)))))
          (when (and (not use-coal-b?) (fx>= B min-gb) (> need-b (gpu-program-moe-tmp-bytes prog)))
            (gpu-prog-ensure-moe-tmp-bytes! prog need-b))
          (let* ((tmp-ok? (and (fx>= (gpu-program-moe-tmp-buf prog) 0)
                               (>= (gpu-program-moe-tmp-bytes prog) need-b)))
                 (gg-ok?  (and tmp-ok? (%gg-all-layers-ready? gg lvec lay-idx-fn)))
                 (mode    (if use-coal-b?
                            'indirect-1cb
                            (wavefront-inram-strided-dispatch-mode #t B gg-ok? min-gb))))
            (cond
              ((eq? mode 'grouped-gemm-1cb)
               (ensure-bk-buf! (fxmax 64 (fx+ (fx* B K) 16)))
               (%submit-grouped-gemm-1cb!
                 c prog enc s gg lvec op-start op-end B pos0 lm? akb p-redk (get-bk-buf)
                 lay-idx-fn lay-gu-op-fn lay-merge-lo-fn lay-b-hm-fn lay-b-ids-fn lay-b-w-fn
                 lay-b-act-fn lay-b-ym-fn lay-H-fn lay-ffe-fn lay-E-fn lay-K-fn lay-act-fn))
              ((eq? mode 'indirect-1cb)
               (%submit-indirect-1cb!
                 c prog enc s lvec op-start op-end B pos0 lm? akb fl-root fl-spec kmin
                 lay-idx-fn lay-gu-op-fn lay-merge-lo-fn lay-b-hm-fn lay-b-ids-fn lay-b-w-fn
                 lay-b-act-fn lay-b-ym-fn lay-H-fn lay-ffe-fn lay-E-fn lay-K-fn lay-act-fn
                 use-coal-b? u-cap))
              (else #f))))))))

;; Single-CB OOPP prefill inline MoE emitter (`AR-3`, `AR-9`):
;; Appends `+dev-disp-use-weights+` (once at layer 0) + 4 Grouped-GEMM MMA dispatches
;; (or 2 Indirect dispatches for `B < min-gb`) directly onto `enc`'s active OOPP tape!
;; Returns `#t` if `op-i` was a MoE op (`moe-gu-op` emitted, `moe-dn-op` consumed), `#f` else.
(def (pre-wired-inram-strided-emit-oopp-op!
       ctx prog (enc : graph-tape-encoder) stg gg-ctx (lays : :vector)
       (l : :fixnum) (op-i : :fixnum) (B : :fixnum) (p-redk : :fixnum)
       (ensure-bk-buf! : :procedure) (get-bk-buf : :procedure)
       (lay-gu-op-fn : :procedure) (lay-dn-op-fn : :procedure)
       (lay-b-hm-fn : :procedure) (lay-b-ids-fn : :procedure) (lay-b-w-fn : :procedure)
       (lay-b-act-fn : :procedure) (lay-b-ym-fn : :procedure)
       (lay-H-fn : :procedure) (lay-ffe-fn : :procedure) (lay-E-fn : :procedure)
       (lay-K-fn : :procedure) (lay-act-fn : :procedure)) => :boolean
  (if (or (not (pre-wired-inram-strided-ctx? ctx))
          (pre-wired-inram-strided-ctx-closed? (:- ctx pre-wired-inram-strided-ctx))
          (fx< l 0) (fx>= l (vector-length lays)))
    #f
    (let* ((lay   (vector-ref lays l))
           (gu-op (:- (lay-gu-op-fn lay) :fixnum))
           (dn-op (:- (lay-dn-op-fn lay) :fixnum)))
      (cond
        ((fx= op-i dn-op) #t)
        ((not (fx= op-i gu-op)) #f)
        (else
         (let* ((c      (:- ctx pre-wired-inram-strided-ctx))
                (sp?    (pre-wired-inram-strided-ctx-split-gu? c))
                (s      (:- stg pre-wired-transient-staging))
                (su     (and sp? (:- (pre-wired-inram-strided-ctx-stg-up c) pre-wired-split-up-staging)))
                (ts     (and sp? (:- (pre-wired-split-up-staging-ind-table su) expert-slab-split-ind-table)))
                (tf     (and (not sp?) (:- (pre-wired-transient-staging-ind-table s) expert-slab-ind-table)))
                (gg     (:- gg-ctx pre-wired-grouped-gemm-ctx))
                (H      (:- (lay-H-fn lay) :fixnum)) (ff-e (:- (lay-ffe-fn lay) :fixnum))
                (E      (:- (lay-E-fn lay) :fixnum)) (K (:- (lay-K-fn lay) :fixnum)) (act (:- (lay-act-fn lay) :fixnum))
                (need-b (* B K H 4))
                (min-gb (wavefront-inram-min-verify-gg-batch
                          E K (:- (.@ WavefrontInRamStridedPolicy. min-verify-grouped-gemm-batch) :fixnum)))
                (tmp    (pre-wired-inram-strided-ctx-tape-u8 c))
                (cur    0))
           (when (fx= l 0)
             (pack-gpu-dispatch-256b! tmp cur +dev-disp-use-weights+ 0 0 0 0 0 0 0 '() '())
             (set! cur (fx+ cur 1))
             (set! (pre-wired-inram-strided-ctx-prefill-1cb c) (fx+ (pre-wired-inram-strided-ctx-prefill-1cb c) 1)))
           (when (and (fx>= B min-gb) (> need-b (gpu-program-moe-tmp-bytes prog)))
             (gpu-prog-ensure-moe-tmp-bytes! prog need-b))
           (let* ((tmp-ok? (and (fx>= (gpu-program-moe-tmp-buf prog) 0) (>= (gpu-program-moe-tmp-bytes prog) need-b)))
                  (h-ids (%h-dev (:- (lay-b-ids-fn lay) :fixnum))) (h-tw (%h-dev (:- (lay-b-w-fn lay) :fixnum)))
                  (h-hm (%h-dev (:- (lay-b-hm-fn lay) :fixnum))) (h-ma (%h-dev (:- (lay-b-act-fn lay) :fixnum)))
                  (h-ym (%h-dev (:- (lay-b-ym-fn lay) :fixnum)))
                  (h-e2g (%h-dev (s32vector-ref (if sp? (expert-slab-split-ind-table-e2addr-g-bufs ts) (expert-slab-ind-table-e2addr-gu-bufs tf)) l)))
                  (h-e2u (if sp? (%h-dev (s32vector-ref (expert-slab-split-ind-table-e2addr-u-bufs ts) l)) 0))
                  (h-e2d (%h-dev (s32vector-ref (if sp? (expert-slab-split-ind-table-e2addr-d-bufs ts) (expert-slab-ind-table-e2addr-dn-bufs tf)) l))))
             (if (and (fx>= B min-gb) tmp-ok? (%gg-layer-ready? gg l))
               (let* ((_bk (ensure-bk-buf! (fxmax 64 (fx+ (fx* B K) 16)))) (h-bks (%h-dev (get-bk-buf)))
                      (h-bkt (%h-dev (gpu-program-moe-buckets-buf prog))) (h-ymp (%h-dev (gpu-program-moe-tmp-buf prog)))
                      (h-wsrc (%h-dev (pre-wired-grouped-gemm-ctx-wave-src-buf gg))) (wsrc-o (fx* l (fx* +ir-wgg-max-exp+ 4)))
                      (h-sgu (%h-dev (pre-wired-transient-staging-stage-gu-buf s)))
                      (h-sup (if sp? (%h-dev (pre-wired-split-up-staging-stage-up-buf su)) 0))
                      (h-sdn (%h-dev (pre-wired-transient-staging-stage-dn-buf s)))
                      (sgu-s (:- (pre-wired-transient-staging-gu-stride s) :fixnum))
                      (sup-s (if sp? (:- (pre-wired-split-up-staging-up-stride su) :fixnum) 0))
                      (sdn-s (:- (pre-wired-transient-staging-dn-stride s) :fixnum)))
                 (pack-gpu-dispatch-256b! tmp cur +dev-disp-tg+ (pre-wired-grouped-gemm-ctx-pso-coal gg) 1 1 1 128 1 1
                   (list (list 0 h-ids) (list 1 h-tw) (list 2 h-wsrc wsrc-o) (list 3 h-bkt) (list 4 h-bks 0))
                   (list (list 5 B) (list 6 K) (list 7 E) (list 8 ff-e) (list 9 H) (list 10 1)))
                 (if sp?
                   (pack-gpu-dispatch-256b! tmp (fx+ cur 1) +dev-disp-indirect+ (s32vector-ref (pre-wired-grouped-gemm-ctx-pso-gu-v gg) l) 0 0 0 (s32vector-ref (pre-wired-grouped-gemm-ctx-gu-tg-v gg) l) 1 1
                     (list (list 0 h-e2g) (list 1 h-e2u) (list 2 h-sgu) (list 3 h-sup) (list 4 h-wsrc wsrc-o) (list 5 h-hm) (list 6 h-bkt) (list 7 h-ma))
                     (list (list 8 H) (list 9 ff-e) (list 10 K) (list 11 act) (list 12 sgu-s) (list 13 sup-s))
                     h-bkt +ir-indir-gu-a-off+)
                   (pack-gpu-dispatch-256b! tmp (fx+ cur 1) +dev-disp-indirect+ (s32vector-ref (pre-wired-grouped-gemm-ctx-pso-gu-v gg) l) 0 0 0 (s32vector-ref (pre-wired-grouped-gemm-ctx-gu-tg-v gg) l) 1 1
                     (list (list 0 h-e2g) (list 1 h-sgu) (list 2 h-wsrc wsrc-o) (list 3 h-hm) (list 4 h-bkt) (list 5 h-ma))
                     (list (list 6 H) (list 7 ff-e) (list 8 K) (list 9 act) (list 10 sgu-s))
                     h-bkt +ir-indir-gu-a-off+))
                 (pack-gpu-dispatch-256b! tmp (fx+ cur 2) +dev-disp-indirect+ (s32vector-ref (pre-wired-grouped-gemm-ctx-pso-dn-v gg) l) 0 0 0 128 1 1
                   (list (list 0 h-e2d) (list 1 h-sdn) (list 2 h-wsrc wsrc-o) (list 3 h-ma) (list 4 h-bkt) (list 5 h-ymp))
                   (list (list 6 H) (list 7 ff-e) (list 8 K) (list 9 sdn-s))
                   h-bkt +ir-indir-dn-a-off+)
                 (pack-gpu-dispatch-256b! tmp (fx+ cur 3) +dev-disp-tg+ p-redk (%ceil-div H 256) B 1 256 1 1
                   (list (list 0 h-ymp) (list 1 h-tw) (list 2 h-bks 0) (list 3 h-ym))
                   (list (list 4 H) (list 5 K)))
                 (set! (pre-wired-grouped-gemm-ctx-waves-count gg) (fx+ (pre-wired-grouped-gemm-ctx-waves-count gg) 1))
                 (set! cur (fx+ cur 4)))
               (let* ((h-wbuf (%h-dev (s32vector-ref (if sp? (expert-slab-split-ind-table-eff-w-bufs ts) (expert-slab-ind-table-eff-w-bufs tf)) l)))
                      (h-mf (%h-dev (if sp? (expert-slab-split-ind-table-miss-flag-buf ts) (expert-slab-ind-table-miss-flag-buf tf))))
                      (p-gu (s32vector-ref (if sp? (expert-slab-split-ind-table-pso-gu-ind-v ts) (expert-slab-ind-table-pso-gu-ind-v tf)) l))
                      (p-dn (s32vector-ref (if sp? (expert-slab-split-ind-table-pso-dn-ind-v ts) (expert-slab-ind-table-pso-dn-ind-v tf)) l))
                      (mpk (fxior (fxarithmetic-shift-left l 16) (fxior (fxarithmetic-shift-left (fxand K 255) 8) (fxand act 255)))))
                 (if sp?
                   (pack-gpu-dispatch-256b! tmp cur +dev-disp-tg+ p-gu (%ceil-div ff-e 4) (fx* B K) 1 64 1 1
                     (list (list 0 h-e2g) (list 1 h-e2u) (list 2 h-ids) (list 3 h-tw) (list 4 h-hm) (list 5 h-ma) (list 6 h-wbuf) (list 7 h-mf))
                     (list (list 8 H) (list 9 ff-e) (list 10 E) (list 11 K) (list 12 +ir-q16-exact+) (list 13 +ir-q16-exact+) (list 14 mpk)))
                   (pack-gpu-dispatch-256b! tmp cur +dev-disp-tg+ p-gu (%ceil-div ff-e 4) (fx* B K) 1 64 1 1
                     (list (list 0 h-e2g) (list 1 h-ids) (list 2 h-tw) (list 3 h-hm) (list 4 h-ma) (list 5 h-wbuf) (list 6 h-mf))
                     (list (list 7 H) (list 8 ff-e) (list 9 E) (list 10 K) (list 11 +ir-q16-exact+) (list 12 +ir-q16-exact+) (list 13 mpk))))
                 (pack-gpu-dispatch-256b! tmp (fx+ cur 1) +dev-disp-tg+ p-dn (%ceil-div H 4) B 1 256 1 1
                   (list (list 0 h-e2d) (list 1 h-ids) (list 2 h-ma) (list 3 h-wbuf) (list 4 h-ym) (list 5 h-mf))
                   (list (list 6 H) (list 7 ff-e) (list 8 E) (list 9 K)))
                 (set! cur (fx+ cur 2))))
             (graph-tape-append-raw-tape! enc tmp cur)
             #t)))))))

(def (pre-wired-inram-strided-close! ctx prog) => :void
  (when (and (pre-wired-inram-strided-ctx? ctx)
             (not (pre-wired-inram-strided-ctx-closed? (:- ctx pre-wired-inram-strided-ctx))))
    (let ((c (:- ctx pre-wired-inram-strided-ctx)))
      (set! (pre-wired-inram-strided-ctx-closed? c) #t)
      (when prog
        (let ((nl  (pre-wired-inram-strided-ctx-n-layers c))
              (sp? (pre-wired-inram-strided-ctx-split-gu? c))
              (gwv (pre-wired-inram-strided-ctx-full-gu-wids c))
              (uwv (pre-wired-inram-strided-ctx-full-up-wids c))
              (dwv (pre-wired-inram-strided-ctx-full-dn-wids c)))
          (do ((l 0 (fx+ l 1))) ((fx>= l nl))
            (when (fx>= (s32vector-ref gwv l) 0)
              (gpu-prog-unbind-weight-slice! prog (s32vector-ref gwv l))
              (s32vector-set! gwv l -1))
            (when (and sp? (fx>= (s32vector-ref uwv l) 0))
              (gpu-prog-unbind-weight-slice! prog (s32vector-ref uwv l))
              (s32vector-set! uwv l -1))
            (when (fx>= (s32vector-ref dwv l) 0)
              (gpu-prog-unbind-weight-slice! prog (s32vector-ref dwv l))
              (s32vector-set! dwv l -1)))))))
  (void))

(def (pre-wired-inram-strided-stats ctx) => :list
  (if (not (pre-wired-inram-strided-ctx? ctx))
    '((inram-strided . #f) (inram-1cb-prefill . 0) (inram-1cb-decode . 0) (inram-1cb-verify-gg . 0)
      (inram-dag-tapes . 0) (inram-dag-barriers-emitted . 0) (inram-dag-barriers-saved . 0))
    (let ((c (:- ctx pre-wired-inram-strided-ctx)))
      (list (cons 'inram-strided     #t)
            (cons 'inram-1cb-prefill (pre-wired-inram-strided-ctx-prefill-1cb c))
            (cons 'inram-1cb-decode  (pre-wired-inram-strided-ctx-decode-1cb c))
            (cons 'inram-1cb-verify-gg (pre-wired-inram-strided-ctx-verify-gg-1cb c))
            (cons 'inram-dag-tapes (pre-wired-inram-strided-ctx-dag-tapes c))
            (cons 'inram-dag-barriers-emitted (pre-wired-inram-strided-ctx-dag-bars-emit c))
            (cons 'inram-dag-barriers-saved (pre-wired-inram-strided-ctx-dag-bars-saved c))))))
