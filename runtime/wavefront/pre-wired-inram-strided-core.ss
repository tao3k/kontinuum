;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/wavefront/pre-wired-inram-strided-core
;;;
;;; Core Context, Strided 64-Bit `e2addr` Hydration, Cache-Key Governance,
;;; and All-Layer Grouped-GEMM 1-CB Submission for In-RAM Zero-Copy MoE.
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
                 wavefront-inram-clean-mmap-admissible?)
        (only-in :tao3k/kontinuum/std/lease/fused-prefill-verify-and-hotcore-closure
                 fp-lmhead-row-offset)
        (only-in :tao3k/kontinuum/std/algorithms/concurrent-tape-dag
                 make-dag-access make-dag-node
                 dag-extract-conservative-node
                 dag-compile-segmented-concurrent-tape!
                 dag-concurrent-profitable?)
        (only-in :tao3k/kontinuum/runtime/concurrency/ws-steal-pool
                 default-ws-pool-for-each-range!)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/inram-strided-policy
                 WavefrontInRamStridedPolicy.
                 wavefront-inram-strided-admissible?
                 wavefront-inram-concurrent-dag-enabled?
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
  +ir-wgg-tier1+
  +ir-wgg-max-exp+
  +ir-indir-gu-a-off+
  +ir-indir-dn-a-off+
  +ir-q16-exact+
  %h-dev
  %ceil-div
  %ir-ensure-tape!
  %ir-cache-hit-values
  %ir-collect-seg-pos-patches
  %ir-pack-wgg-layer!
  %ir-record-wgg-moe-dag!
  %ir-cache-key
  %submit-grouped-gemm-1cb!
  inram-recurrent-save-flag
  pre-wired-inram-strided-create!
  pre-wired-inram-strided-close!
  pre-wired-inram-strided-stats)

(declare (block) (standard-bindings) (extended-bindings))

(def +ir-wgg-tier1+      #xFFFFFFFE)
(def +ir-wgg-max-exp+    512)
(def +ir-indir-gu-a-off+ 24)
(def +ir-indir-dn-a-off+ 36)
(def +ir-q16-exact+      65536)

;; Lean-bound recurrent GDN snapshot submit flag (`inram_indcache_recurrent_key_and_save_flag_sound`):
;; forwards `save_recur_in = 1` iff armed and range reaches `nops`.
(def (inram-recurrent-save-flag (save-recur-in? : :boolean) (op-end : :fixnum) (nops : :fixnum)) => :fixnum
  (if (and save-recur-in? (fx= op-end nops)) 1 0))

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
    (let ()
      (def nc (let lp ((c (fxmax 1024 (pre-wired-inram-strided-ctx-tape-cap ctx))))
                (if (fx>= c need) c (lp (fx* c 2)))))
      (def nt (make-u8vector (fx* nc +dev-disp-bytes+) 0))
      (set! (pre-wired-inram-strided-ctx-tape-u8 ctx) nt)
      (set! (pre-wired-inram-strided-ctx-tape-cap ctx) nc)
      nt)))

;; Read slot 0's 64-bit `MTLBuffer.gpuAddress + bo` once and populate all `E` strided addresses.
(def (%hydrate-strided-e2addr! prog (e2-bid : :fixnum) (full-wid : :fixnum)
                               (E : :fixnum) (stride : :integer)) => :boolean
  (def rc (gpu-prog-write-handle-gpu-addr! prog e2-bid 0 (bitwise-ior +dev-buf-weight+ full-wid)))
  (if (not (and (fixnum? rc) (fx= rc 0)))
    #f
    (let ((tmp2 (make-u32vector 2 0)))
      (gpu-prog-read-u32! prog e2-bid 0 tmp2 2)
      (let ((base64 (+ (u32vector-ref tmp2 0) (* (u32vector-ref tmp2 1) 4294967296))))
        (if (<= base64 0)
          #f
          (let ((out (make-u32vector (fx* E 2) 0)))
            (do ((e 0 (fx+ e 1))) ((fx>= e E))
              (let (a (wavefront-strided-expert-addr base64 e stride))
                (u32vector-set! out (fx* e 2) (bitwise-and a #xFFFFFFFF))
                (u32vector-set! out (fx+ (fx* e 2) 1) (bitwise-and (arithmetic-shift a -32) #xFFFFFFFF))))
            (gpu-prog-write-u32! prog e2-bid 0 out (fx* E 2))
            #t))))))

(def (%find-seg-tpl (enc : graph-tape-encoder) (su : :u8vector))
  (let (ht (graph-tape-encoder-tape-cache enc))
    (and (hash-table? ht)
         (let/cc ret
           (hash-for-each
             (lambda (_k v)
               (when (and (compiled-tape-template? v)
                          (eq? (compiled-tape-template-tape-u8 (:- v compiled-tape-template)) su))
                 (ret v)))
             ht)
           #f))))

;; Replay a cached 1-CB template entry by applying `pos0` and optional OOPP KV-pos patches.
(def (%ir-cache-hit-values (enc : graph-tape-encoder) (ent : :vector) (pos0 : :fixnum))
  (def u (vector-ref ent 0))
  (set! (graph-tape-encoder-cache-hits enc) (fx+ (graph-tape-encoder-cache-hits enc) 1))
  (when (fx>= (vector-length ent) 5)
    (let (lnb (:- (vector-ref ent 4) :fixnum))
      (when (fx> lnb 0) (set! (graph-tape-encoder-last-lm-nb enc) lnb))))
  (apply-tape-pos-patches! u (vector-ref ent 2) (vector-ref ent 3) pos0)
  (when (graph-tape-oopp-compacted? enc)
    (graph-tape-patch-oopp-kv-pos! enc u (vector-ref ent 2) (vector-ref ent 3)))
  (values u (vector-ref ent 1)))

;; Accumulate shifted `pos0` / `pos0+1` patch offsets for one compiled segment into `(p0, p1)`.
(def (%ir-collect-seg-pos-patches (enc : graph-tape-encoder) (su8 : :u8vector)
                                  (boff : :fixnum) (p0 : :list) (p1 : :list))
  (let (tpl (%find-seg-tpl enc su8))
    (if (not tpl)
      (values #f p0 p1)
      (let ()
        (def v0 (compiled-tape-template-pos0-offs (:- tpl compiled-tape-template)))
        (def v1 (compiled-tape-template-pos0p1-offs (:- tpl compiled-tape-template)))
        (do ((j 0 (fx+ j 1))) ((fx>= j (u32vector-length v0)))
          (set! p0 (cons (fx+ boff (u32vector-ref v0 j)) p0)))
        (do ((j 0 (fx+ j 1))) ((fx>= j (u32vector-length v1)))
          (set! p1 (cons (fx+ boff (u32vector-ref v1 j)) p1)))
        (values #t p0 p1)))))

;; Pack 4 WGG dispatches (`coalesce`, `GU`, `DN`, `reduce_k`) for layer `li` at tape slot `c`.
(def (%ir-pack-wgg-layer! (u : :u8vector) (c : :fixnum) (sp? : :boolean)
                          (gg : pre-wired-grouped-gemm-ctx) (stg : pre-wired-transient-staging)
                          su (li : :fixnum) (B : :fixnum) (H : :fixnum) (ff-e : :fixnum)
                          (E : :fixnum) (K : :fixnum) (act : :fixnum) (p-redk : :fixnum)
                          (h-e2g : :fixnum) (h-e2u : :fixnum) (h-e2d : :fixnum)
                          (h-ids : :fixnum) (h-tw : :fixnum) (h-hm : :fixnum)
                          (h-ma : :fixnum) (h-ym : :fixnum)
                          (h-bkt : :fixnum) (h-ymp : :fixnum) (h-bks : :fixnum)) => :fixnum
  (def h-wsrc   (%h-dev (pre-wired-grouped-gemm-ctx-wave-src-buf gg)))
  (def wsrc-off (fx* li (fx* +ir-wgg-max-exp+ 4)))
  (def h-sgu    (%h-dev (pre-wired-transient-staging-stage-gu-buf stg)))
  (def h-sup    (if sp? (%h-dev (pre-wired-split-up-staging-stage-up-buf su)) 0))
  (def h-sdn    (%h-dev (pre-wired-transient-staging-stage-dn-buf stg)))
  (def sgu-s    (:- (pre-wired-transient-staging-gu-stride stg) :fixnum))
  (def sup-s    (if sp? (:- (pre-wired-split-up-staging-up-stride su) :fixnum) 0))
  (def sdn-s    (:- (pre-wired-transient-staging-dn-stride stg) :fixnum))
  (def p-gu     (s32vector-ref (pre-wired-grouped-gemm-ctx-pso-gu-v gg) li))
  (def gu-tg    (s32vector-ref (pre-wired-grouped-gemm-ctx-gu-tg-v gg) li))
  (def p-dn     (s32vector-ref (pre-wired-grouped-gemm-ctx-pso-dn-v gg) li))
  (pack-gpu-dispatch-256b! u c +dev-disp-tg+ (pre-wired-grouped-gemm-ctx-pso-coal gg) 1 1 1 128 1 1
    [[0 h-ids] [1 h-tw] [2 h-wsrc wsrc-off] [3 h-bkt] [4 h-bks 0]]
    [[5 B] [6 K] [7 E] [8 ff-e] [9 H] [10 1]])
  (if sp?
    (pack-gpu-dispatch-256b! u (fx+ c 1) +dev-disp-indirect+ p-gu 0 0 0 gu-tg 1 1
      [[0 h-e2g] [1 h-e2u] [2 h-sgu] [3 h-sup] [4 h-wsrc wsrc-off] [5 h-hm] [6 h-bkt] [7 h-ma]]
      [[8 H] [9 ff-e] [10 K] [11 act] [12 sgu-s] [13 sup-s]]
      h-bkt +ir-indir-gu-a-off+)
    (pack-gpu-dispatch-256b! u (fx+ c 1) +dev-disp-indirect+ p-gu 0 0 0 gu-tg 1 1
      [[0 h-e2g] [1 h-sgu] [2 h-wsrc wsrc-off] [3 h-hm] [4 h-bkt] [5 h-ma]]
      [[6 H] [7 ff-e] [8 K] [9 act] [10 sgu-s]]
      h-bkt +ir-indir-gu-a-off+))
  (pack-gpu-dispatch-256b! u (fx+ c 2) +dev-disp-indirect+ p-dn 0 0 0 128 1 1
    [[0 h-e2d] [1 h-sdn] [2 h-wsrc wsrc-off] [3 h-ma] [4 h-bkt] [5 h-ymp]]
    [[6 H] [7 ff-e] [8 K] [9 sdn-s]]
    h-bkt +ir-indir-dn-a-off+)
  (pack-gpu-dispatch-256b! u (fx+ c 3) +dev-disp-tg+ p-redk (%ceil-div H 256) B 1 256 1 1
    [[0 h-ymp] [1 h-tw] [2 h-bks 0] [3 h-ym]]
    [[4 H] [5 K]])
  (fx+ c 4))

;; Record exact Coffman-Bernstein DAG node descriptors for the 4 WGG MoE dispatches
;; (`coalesce`, `GU`, `DN`, `reduce_k`) so Dense FFN and MoE FFN overlap concurrently
;; while preserving every RAW/WAR/WAW barrier on `h-bkt`, `h-bks`, `h-ma`, `h-ymp`, `h-ym`.
(def (%ir-record-wgg-moe-dag! (dnodes : :vector) (c0 : :fixnum)
                              (h-ids : :fixnum) (h-tw : :fixnum) (h-hm : :fixnum)
                              (h-ma : :fixnum) (h-ym : :fixnum)
                              (h-bkt : :fixnum) (h-ymp : :fixnum) (h-bks : :fixnum)) => :void
  (vector-set! dnodes c0
    (make-dag-node [(make-dag-access h-ids 'all) (make-dag-access h-tw 'all)]
                   [(make-dag-access h-bkt 'all) (make-dag-access h-bks 'all)] #f))
  (vector-set! dnodes (fx+ c0 1)
    (make-dag-node [(make-dag-access h-hm 'all) (make-dag-access h-bkt 'all)]
                   [(make-dag-access h-ma 'all)] #f))
  (vector-set! dnodes (fx+ c0 2)
    (make-dag-node [(make-dag-access h-ma 'all) (make-dag-access h-bkt 'all)]
                   [(make-dag-access h-ymp 'all)] #f))
  (vector-set! dnodes (fx+ c0 3)
    (make-dag-node [(make-dag-access h-ymp 'all) (make-dag-access h-tw 'all) (make-dag-access h-bks 'all)]
                   [(make-dag-access h-ym 'all)] #f))
  (void))

;; Create and hydrate In-RAM Zero-Copy Strided 1-CB context when compute weights fit RAM.
(def (pre-wired-inram-strided-create!
       prog store stg gg-ctx (nl : :fixnum) (E : :fixnum) (lays : :vector)
       (lay-split?-fn : :procedure)
       (lay-gu-path-fn : :procedure) (lay-gu-off-fn : :procedure) (lay-gu-stride-fn : :procedure)
       (lay-dn-path-fn : :procedure) (lay-dn-off-fn : :procedure) (lay-dn-stride-fn : :procedure)
       (stg-up #f) (lay-up-path-fn #f) (lay-up-off-fn #f) (lay-up-stride-fn #f)
       (dkvmib : :fixnum := 0))
  (def max-pct  (:- (.@ WavefrontInRamStridedPolicy. inram-max-file-ram-pct) :fixnum))
  (def file-b   (if store (gguf-mmap-store-compute-bytes store) 0))
  (def ovl-b    (if store (gguf-mmap-store-overlay-bytes store) 0))
  (def comp-mib (if (> file-b 0) (:- (quotient (+ file-b 1048575) 1048576) :fixnum) 0))
  (def ovl-mib  (if (> ovl-b 0) (:- (quotient (+ ovl-b 1048575) 1048576) :fixnum) 0))
  (def smib     (fx+ (if (pre-wired-transient-staging? stg)
                       (pre-wired-transient-staging-staging-mib (:- stg pre-wired-transient-staging)) 0)
                     (if (pre-wired-split-up-staging? stg-up)
                       (pre-wired-split-up-staging-staging-mib (:- stg-up pre-wired-split-up-staging)) 0)))
  (def file-mib (wavefront-thermodynamic-stratum-inram-working-set-mib comp-mib 0 0 ovl-mib 450))
  (def tel      (host-os-detailed-memory-telemetry))
  (def ram-mib  (host-memory-telemetry-total-ram-mib tel))
  (def clean-ok?
    (wavefront-inram-clean-mmap-admissible?
      comp-mib ovl-mib 450 (fxmax 0 dkvmib) smib ram-mib
      (host-memory-telemetry-gpu-working-set-cap-mib tel)
      (host-memory-telemetry-effective-avail-mib tel)
      (host-memory-telemetry-kernel-pressure-level tel)
      (host-memory-telemetry-swapout-pages-per-s tel)))
  (def has-rec? (and (gpu-prog-has-recurrent? prog) #t))
  (def sp0?     (and (fx> nl 0) (and (lay-split?-fn (vector-ref lays 0)) #t)))
  (def ind-f    (and (not sp0?) (pre-wired-transient-staging? stg)
                     (pre-wired-transient-staging-ind-table (:- stg pre-wired-transient-staging))))
  (def ind-s    (and sp0? (pre-wired-split-up-staging? stg-up)
                     (pre-wired-split-up-staging-ind-table (:- stg-up pre-wired-split-up-staging))))
  (def ind-ok?
    (if sp0?
      (and (expert-slab-split-ind-table? ind-s)
           (not (expert-slab-split-ind-table-closed? (:- ind-s expert-slab-split-ind-table)))
           (procedure? lay-up-path-fn) (procedure? lay-up-off-fn) (procedure? lay-up-stride-fn))
      (and (expert-slab-ind-table? ind-f)
           (not (expert-slab-ind-table-closed? (:- ind-f expert-slab-ind-table))))))
  (def gg-ok?   (and (pre-wired-grouped-gemm-ctx? gg-ctx)
                     (not (pre-wired-grouped-gemm-ctx-closed? (:- gg-ctx pre-wired-grouped-gemm-ctx)))))
  (def admit?
    (and clean-ok?
         (if sp0?
           (and (fx> file-mib 0) (fx> ram-mib 0) (fx> nl 0) (fx> E 0) (fx<= E 512)
                gg-ok? ind-ok? (<= (* file-mib 100) (* ram-mib max-pct)))
           (wavefront-inram-strided-admissible? file-mib ram-mib nl E has-rec? gg-ok? ind-ok? max-pct))))
  (if (not admit?)
    #f
    (let ()
      (def gbufs   (if sp0? (expert-slab-split-ind-table-e2addr-g-bufs (:- ind-s expert-slab-split-ind-table))
                     (expert-slab-ind-table-e2addr-gu-bufs (:- ind-f expert-slab-ind-table))))
      (def ubufs   (and sp0? (expert-slab-split-ind-table-e2addr-u-bufs (:- ind-s expert-slab-split-ind-table))))
      (def dbufs   (if sp0? (expert-slab-split-ind-table-e2addr-d-bufs (:- ind-s expert-slab-split-ind-table))
                     (expert-slab-ind-table-e2addr-dn-bufs (:- ind-f expert-slab-ind-table))))
      (def mf-buf  (if sp0? (expert-slab-split-ind-table-miss-flag-buf (:- ind-s expert-slab-split-ind-table))
                     (expert-slab-ind-table-miss-flag-buf (:- ind-f expert-slab-ind-table))))
      (def wsb     (pre-wired-grouped-gemm-ctx-wave-src-buf (:- gg-ctx pre-wired-grouped-gemm-ctx)))
      (def gu-wids (make-s32vector nl -1))
      (def up-wids (make-s32vector (if sp0? nl 0) -1))
      (def dn-wids (make-s32vector nl -1))
      (def wsrc-all (make-u32vector E +ir-wgg-tier1+))
      (def ok? #t)
      (def (unbind-all!)
        (do ((l 0 (fx+ l 1))) ((fx>= l nl))
          (when (fx>= (s32vector-ref gu-wids l) 0) (gpu-prog-unbind-weight-slice! prog (s32vector-ref gu-wids l)))
          (when (and sp0? (fx>= (s32vector-ref up-wids l) 0)) (gpu-prog-unbind-weight-slice! prog (s32vector-ref up-wids l)))
          (when (fx>= (s32vector-ref dn-wids l) 0) (gpu-prog-unbind-weight-slice! prog (s32vector-ref dn-wids l)))))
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
        (begin (unbind-all!) #f)
        (begin
          (gpu-prog-write-u32! prog mf-buf 0 (make-u32vector 1 0) 1)
          (make-pre-wired-inram-strided-ctx
            nl E sp0? stg-up gu-wids up-wids dn-wids
            (make-u8vector (fx* 1024 +dev-disp-bytes+) 0) 1024
            (make-hash-table) #f -1
            0 0 0 0 0 0 #f))))))

;; Partition `ind-cache` by `(save-recur-in?, gdn-readonly, last-plan-linear?)` so recurrent GDN
;; readonly verify (`gdn-ro=1`) never aliases onto commit (`gdn-ro=0`).
(def (%ir-cache-key (ctx : pre-wired-inram-strided-ctx) prog (enc : graph-tape-encoder) tag
                    (B : :fixnum) (op-start : :fixnum) (op-end : :fixnum) (lm? : :boolean) (akb : :fixnum)
                    (fl-root : :fixnum := +ir-q16-exact+) (fl-spec : :fixnum := +ir-q16-exact+) (kmin : :fixnum := 0)
                    (bk-buf : :fixnum := -1) (u-cap : :fixnum := 0))
  (def comp? (graph-tape-oopp-compacted? enc))
  (def rev   (fx+ (object-state-revision (graph-tape-encoder-lib-state enc))
                  (object-state-revision (graph-tape-encoder-tape-state enc))))
  (if (and comp? (fx> B 16))
    #f
    (begin
      (when (or (not (eq? enc (pre-wired-inram-strided-ctx-ind-cache-enc ctx)))
                (not (fx= rev (pre-wired-inram-strided-ctx-ind-cache-rev ctx))))
        (hash-clear! (pre-wired-inram-strided-ctx-ind-cache ctx))
        (set! (pre-wired-inram-strided-ctx-ind-cache-enc ctx) enc)
        (set! (pre-wired-inram-strided-ctx-ind-cache-rev ctx) rev))
      (let* ((rw    (graph-tape-encoder-op-rewriter enc))
             (ph    (graph-tape-encoder-post-op-hook enc))
             (rb-fn (graph-tape-encoder-runtime-bufs-fn enc))
             (rb    (and rb-fn (rb-fn)))
             (rb-at (lambda (idx) (if (and (vector? rb) (fx> (vector-length rb) idx)) (vector-ref rb idx) -1))))
        [tag B op-start op-end lm? akb fl-root fl-spec kmin u-cap comp?
         (if (gpu-program-wave-save-recur-in? prog) 1 0)
         (:- (gpu-program-wave-gdn-readonly? prog) :fixnum)
         (and (gpu-program-last-plan-linear? prog) #t)
         (and rw (car rw)) (and ph (car ph)) (graph-tape-rewriter-subtags enc)
         (if lm? (graph-tape-encoder-shortlist-buf-id enc) -1)
         (if lm? (graph-tape-encoder-shortlist-len enc) 0)
         (if lm? (graph-tape-shortlist-q4gpu-buf-id enc) -1)
         (if lm? (graph-tape-shortlist-q4gpu-len enc) 0)
         (if lm? (fp-lmhead-row-offset B) 0)
         (graph-tape-encoder-moe-verify-count enc) (graph-tape-encoder-moe-confine-buf-id enc)
         (rb-at 0) (rb-at 1) (rb-at 3) (rb-at 8) bk-buf
         (if lm? (graph-tape-shortlist-q6kgpu-buf-id enc) -1)
         (if lm? (graph-tape-shortlist-q6kgpu-len enc) 0)]))))

;; Tape-cached 1-CB All-Layer Grouped-GEMM (fused + split-GU).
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
  (def m    (vector-length lvec))
  (def sp?  (pre-wired-inram-strided-ctx-split-gu? ctx))
  (def ckey (%ir-cache-key ctx prog enc 'gg B op-start op-end lm? akb +ir-q16-exact+ +ir-q16-exact+ 0 bk-slot-buf))
  (def ht   (pre-wired-inram-strided-ctx-ind-cache ctx))
  (def ent  (and ckey (hash-get ht ckey)))
  (def (build-tape)
    (set! (graph-tape-encoder-cache-misses enc) (fx+ (graph-tape-encoder-cache-misses enc) 1))
    (let* ((su    (and sp? (:- (pre-wired-inram-strided-ctx-stg-up ctx) pre-wired-split-up-staging)))
           (ts    (and sp? (:- (pre-wired-split-up-staging-ind-table su) expert-slab-split-ind-table)))
           (tf    (and (not sp?) (:- (pre-wired-transient-staging-ind-table stg) expert-slab-ind-table)))
           (gbufs (if sp? (expert-slab-split-ind-table-e2addr-g-bufs ts) (expert-slab-ind-table-e2addr-gu-bufs tf)))
           (ubufs (and sp? (expert-slab-split-ind-table-e2addr-u-bufs ts)))
           (dbufs (if sp? (expert-slab-split-ind-table-e2addr-d-bufs ts) (expert-slab-ind-table-e2addr-dn-bufs tf)))
           (h-bkt (%h-dev (gpu-program-moe-buckets-buf prog)))
           (h-ymp (%h-dev (gpu-program-moe-tmp-buf prog)))
           (h-bks (%h-dev bk-slot-buf)))
      (let-values (((segs-rev tot-nd)
                    (let lp ((k 0) (cur-op op-start) (sacc '()) (ndacc 1))
                      (if (fx>= k m)
                        (let-values (((tu8 nd _sr) (graph-tape-compile-or-patch-range! enc cur-op op-end B pos0 lm? akb)))
                          (values (cons (vector 'seg tu8 nd) sacc) (fx+ ndacc nd)))
                        (let* ((lay   (vector-ref lvec k))
                               (gu-op (:- (lay-gu-op-fn lay) :fixnum))
                               (mlo   (:- (lay-merge-lo-fn lay) :fixnum)))
                          (let-values (((tu8 nd _sr) (graph-tape-compile-or-patch-range! enc cur-op gu-op B pos0 #f akb)))
                            (lp (fx+ k 1) mlo
                                (cons (vector 'gg lay) (cons (vector 'seg tu8 nd) sacc))
                                (fx+ ndacc (fx+ nd 4)))))))))
        (let ((u (%ir-ensure-tape! ctx (fx+ tot-nd 16)))
              (dnodes (make-vector (fx+ tot-nd 16) #f))
              (c 1) (p0 '()) (p1 '()) (ok-t? (and ckey #t)))
          (pack-gpu-dispatch-256b! u 0 +dev-disp-use-weights+ 0 0 0 0 0 0 0 '() '())
          (vector-set! dnodes 0 (make-dag-node '() '() #t))
          (for-each
            (lambda (it)
              (if (eq? (vector-ref it 0) 'seg)
                (let ((su8 (vector-ref it 1)) (nd (vector-ref it 2)))
                  (when (fx> nd 0)
                    (let ((boff (fx* c +dev-disp-bytes+))
                          (snv  (graph-tape-dag-lookup su8)))
                      (subu8vector-move! su8 0 (fx* nd +dev-disp-bytes+) u boff)
                      (do ((j 0 (fx+ j 1))) ((fx>= j nd))
                        (vector-set! dnodes (fx+ c j)
                          (if (and (vector? snv) (fx< j (vector-length snv)))
                            (vector-ref snv j)
                            (dag-extract-conservative-node su8 j))))
                      (when ok-t?
                        (let-values (((found? np0 np1) (%ir-collect-seg-pos-patches enc su8 boff p0 p1)))
                          (if found? (begin (set! p0 np0) (set! p1 np1)) (set! ok-t? #f))))
                      (set! c (fx+ c nd)))))
                (let* ((lay   (vector-ref it 1)) (li (:- (lay-idx-fn lay) :fixnum))
                       (h-ids (%h-dev (:- (lay-b-ids-fn lay) :fixnum)))
                       (h-tw  (%h-dev (:- (lay-b-w-fn lay) :fixnum)))
                       (h-hm  (%h-dev (:- (lay-b-hm-fn lay) :fixnum)))
                       (h-ma  (%h-dev (:- (lay-b-act-fn lay) :fixnum)))
                       (h-ym  (%h-dev (:- (lay-b-ym-fn lay) :fixnum)))
                       (c0    c))
                  (set! c
                    (%ir-pack-wgg-layer!
                      u c sp? gg stg su li B
                      (:- (lay-H-fn lay) :fixnum) (:- (lay-ffe-fn lay) :fixnum)
                      (:- (lay-E-fn lay) :fixnum) (:- (lay-K-fn lay) :fixnum) (:- (lay-act-fn lay) :fixnum)
                      p-redk
                      (%h-dev (s32vector-ref gbufs li))
                      (if sp? (%h-dev (s32vector-ref ubufs li)) 0)
                      (%h-dev (s32vector-ref dbufs li))
                      h-ids h-tw h-hm h-ma h-ym
                      h-bkt h-ymp h-bks))
                  (%ir-record-wgg-moe-dag! dnodes c0 h-ids h-tw h-hm h-ma h-ym h-bkt h-ymp h-bks))))
            (reverse segs-rev))
          (if (and ok-t? ckey)
            (let* ((p0v0 (list->u32vector (reverse p0)))
                   (p1v0 (list->u32vector (reverse p1)))
                   (store-entry!
                     (lambda (uc nd vp0 vp1)
                       (when (or (not (graph-tape-oopp-compacted? enc))
                                 (graph-tape-patch-oopp-kv-pos! enc uc vp0 vp1))
                         (hash-put! ht ckey (vector uc nd vp0 vp1 (graph-tape-encoder-last-lm-nb enc))))
                       (values uc nd))))
              (if (not (wavefront-inram-concurrent-dag-enabled?))
                (let ((uc (make-u8vector (fx* (fx+ c 16) +dev-disp-bytes+) 0)))
                  (subu8vector-move! u 0 (fx* c +dev-disp-bytes+) uc 0)
                  (store-entry! uc c p0v0 p1v0))
                (let* ((nv  (make-vector c #f))
                       (par (lambda (fn items)
                              (let* ((v   (list->vector items))
                                     (ln  (vector-length v))
                                     (out (make-vector ln #f)))
                                (default-ws-pool-for-each-range! 4 ln
                                  (lambda (_wid _scratch lo hi)
                                    (do ((i lo (fx+ i 1))) ((fx>= i hi))
                                      (vector-set! out i (fn (vector-ref v i))))))
                                (vector->list out)))))
                  (do ((k 0 (fx+ k 1))) ((fx>= k c))
                    (vector-set! nv k (or (vector-ref dnodes k) (dag-extract-conservative-node u k))))
                  (let-values (((du8 dnd dp0 dp1 nbars nsav)
                                (dag-compile-segmented-concurrent-tape! u nv p0v0 p1v0 par)))
                    (if (dag-concurrent-profitable? (fxmax 0 (fx- c 1)) nbars 10)
                      (let ((uc (make-u8vector (fx* (fx+ dnd 16) +dev-disp-bytes+) 0)))
                        (subu8vector-move! du8 0 (fx* dnd +dev-disp-bytes+) uc 0)
                        (set! (pre-wired-inram-strided-ctx-dag-tapes ctx)
                          (fx+ (pre-wired-inram-strided-ctx-dag-tapes ctx) 1))
                        (set! (pre-wired-inram-strided-ctx-dag-bars-emit ctx)
                          (fx+ (pre-wired-inram-strided-ctx-dag-bars-emit ctx) nbars))
                        (set! (pre-wired-inram-strided-ctx-dag-bars-saved ctx)
                          (fx+ (pre-wired-inram-strided-ctx-dag-bars-saved ctx) nsav))
                        (store-entry! uc dnd dp0 dp1))
                      (let ((uc (make-u8vector (fx* (fx+ c 16) +dev-disp-bytes+) 0)))
                        (subu8vector-move! u 0 (fx* c +dev-disp-bytes+) uc 0)
                        (store-entry! uc c p0v0 p1v0)))))))
            (values u c))))))
  (let-values (((tape cur) (if ent (%ir-cache-hit-values enc ent pos0) (build-tape))))
    (set! (pre-wired-grouped-gemm-ctx-waves-count gg) (fx+ (pre-wired-grouped-gemm-ctx-waves-count gg) m))
    (if (fx>= B (:- (.@ WavefrontInRamStridedPolicy. min-prefill-1cb-batch) :fixnum))
      (set! (pre-wired-inram-strided-ctx-prefill-1cb ctx) (fx+ (pre-wired-inram-strided-ctx-prefill-1cb ctx) 1))
      (set! (pre-wired-inram-strided-ctx-verify-gg-1cb ctx) (fx+ (pre-wired-inram-strided-ctx-verify-gg-1cb ctx) 1)))
    (gpu-prog-submit-tape! prog tape cur
      (inram-recurrent-save-flag (and (gpu-program-wave-save-recur-in? prog) #t) op-end (gpu-prog-op-count prog)))))

(def (pre-wired-inram-strided-close! ctx prog) => :void
  (when (and (pre-wired-inram-strided-ctx? ctx)
             (not (pre-wired-inram-strided-ctx-closed? (:- ctx pre-wired-inram-strided-ctx))))
    (let ()
      (def c (:- ctx pre-wired-inram-strided-ctx))
      (set! (pre-wired-inram-strided-ctx-closed? c) #t)
      (when prog
        (let ()
          (def nl  (pre-wired-inram-strided-ctx-n-layers c))
          (def sp? (pre-wired-inram-strided-ctx-split-gu? c))
          (def gwv (pre-wired-inram-strided-ctx-full-gu-wids c))
          (def uwv (pre-wired-inram-strided-ctx-full-up-wids c))
          (def dwv (pre-wired-inram-strided-ctx-full-dn-wids c))
          (def (unbind-at! v l)
            (when (fx>= (s32vector-ref v l) 0)
              (gpu-prog-unbind-weight-slice! prog (s32vector-ref v l))
              (s32vector-set! v l -1)))
          (do ((l 0 (fx+ l 1))) ((fx>= l nl))
            (unbind-at! gwv l)
            (when sp? (unbind-at! uwv l))
            (unbind-at! dwv l))))))
  (void))

(def (pre-wired-inram-strided-stats ctx) => :list
  (if (not (pre-wired-inram-strided-ctx? ctx))
    '((inram-strided . #f) (inram-1cb-prefill . 0) (inram-1cb-decode . 0) (inram-1cb-verify-gg . 0)
      (inram-dag-tapes . 0) (inram-dag-barriers-emitted . 0) (inram-dag-barriers-saved . 0))
    (let (c (:- ctx pre-wired-inram-strided-ctx))
      `((inram-strided              . #t)
        (inram-1cb-prefill          . ,(pre-wired-inram-strided-ctx-prefill-1cb c))
        (inram-1cb-decode           . ,(pre-wired-inram-strided-ctx-decode-1cb c))
        (inram-1cb-verify-gg        . ,(pre-wired-inram-strided-ctx-verify-gg-1cb c))
        (inram-dag-tapes            . ,(pre-wired-inram-strided-ctx-dag-tapes c))
        (inram-dag-barriers-emitted . ,(pre-wired-inram-strided-ctx-dag-bars-emit c))
        (inram-dag-barriers-saved   . ,(pre-wired-inram-strided-ctx-dag-bars-saved c))))))
