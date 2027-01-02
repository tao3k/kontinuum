;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;; Pre-wired expert slab driver core structs, hooks, bind-hook, and Tier-1 materialization.

(import :std/sync/concurrent
        (only-in :clan/poo/object .@)
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/interface ewm.)
        :tao3k/kontinuum/std/lease/pre-wired-expert-slab-pool
        :tao3k/kontinuum/std/lease/holographic-residency-corouting
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
                 host-os-detailed-memory-telemetry
                 host-memory-telemetry-kernel-pressure-level
                 host-memory-telemetry-swapout-pages-per-s)
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
                 coerce-information-certificate
                 cert-moe-corouting-alpha-q16
                 cert-residency-mass-floor-q16)
        "gguf-mmap-store.ss"
        "device-program.ss"
        "lumi-nocache-slab.ss"
        "pre-wired-transient-staging.ss"
        "pre-wired-split-moe-ops.ss"
        "layer-residency-pipeline.ss"
        (only-in "expert-slab-hot-reload.ss"
                 expert-slab-ind-table expert-slab-ind-table?
                 expert-slab-ind-table-cooldown-left-set!
                 expert-slab-ind-table-roi-score
                 expert-slab-ind-table-roi-score-set!)
        (only-in "per-expert-sliced-driver.ss"
                 +lazy-expert-wid-base+
                 current-per-expert-sliced-moe-mode
                 gguf-header-requests-per-expert-sliced?))

(export #t)

(declare (block) (standard-bindings) (extended-bindings))

(def +ggml-type-q4-0+ 2) (def +ggml-type-q5-0+ 6) (def +ggml-type-q8-0+ 8) (def +ggml-type-q4-k+ 12) (def +slot-absent-u32+ 65535)
(def +pool-drivers-by-prog+ (make-concurrent-table 16 eq? eq?-hash))
(def +slab-caller-floor-rank+ (make-concurrent-table 16 eq? eq?-hash))
(def +slab-live-emp-p-milli+ (make-concurrent-table 16 eq? eq?-hash))
(def +pool-slab-hooks+ (make-concurrent-table 4 eq? eq?-hash))
(def (pre-wired-expert-slab-driver-set-observe-hook! fn) => :void (concurrent-table-set! +pool-slab-hooks+ 'observe fn) (void))
(def (pre-wired-expert-slab-driver-set-stats-hook! fn) => :void (concurrent-table-set! +pool-slab-hooks+ 'stats fn) (void))
(def (pre-wired-expert-slab-driver-set-handoff-hook! fn) => :void (concurrent-table-set! +pool-slab-hooks+ 'prefill-handoff fn) (void))
(def (pre-wired-expert-slab-driver-set-quiescent-promote-hook! fn) => :void (concurrent-table-set! +pool-slab-hooks+ 'quiescent-promote fn) (void))
(def (pre-wired-expert-slab-driver-set-midturn-promote-hook! fn) => :void (concurrent-table-set! +pool-slab-hooks+ 'midturn-promote fn) (void))
(def (pre-wired-expert-slab-driver-set-midturn-blit-hook! fn) => :void (concurrent-table-set! +pool-slab-hooks+ 'midturn-blit fn) (void))

(def (%str-suffix? (s : :string) (suf : :string)) => :boolean
  (let ((n (string-length s)) (m (string-length suf))) (and (fx>= n m) (string=? (substring s (fx- n m) n) suf))))
(def (%ceil-div (a : :fixnum) (b : :fixnum)) => :fixnum (if (or (fx<= a 0) (fx<= b 0)) 0 (fxquotient (fx+ a (fx- b 1)) b)))
(def (%align-up (x : :fixnum) (a : :fixnum)) => :fixnum (if (fx<= a 0) x (fx* (fxquotient (fx+ x (fx- a 1)) a) a)))
(def (%h-dev (bid : :fixnum)) => :fixnum (bitwise-ior +dev-buf-device+ bid))
(def (gguf-header-requests-pre-wired-pool? (gguf-path : :string)) => :boolean
  (let ((mode (current-per-expert-sliced-moe-mode)))
    (and (not (or (not mode) (eq? mode 'off) (eq? mode 'sliced) (eq? mode 'law31))) (gguf-header-requests-per-expert-sliced? gguf-path))))

(defstruct pre-wired-slab-layer
  ((layer-idx : :fixnum) (router-op : :fixnum) (router-end : :fixnum) (dense-lo : :fixnum) (dense-hi : :fixnum)
   (moe-gu-op : :fixnum) (moe-dn-op : :fixnum) (merge-lo : :fixnum) (b-hm : :fixnum) (b-top-ids : :fixnum)
   (b-top-w : :fixnum) (b-moe-act : :fixnum) (b-ym : :fixnum) (H : :fixnum) (ff-e : :fixnum)
   (n-experts : :fixnum) (top-k : :fixnum) (act-kind : :fixnum)
   (gu-path : :string) (gu-base-off : :integer) (gu-stride : :integer) (gu-type : :fixnum)
   (split-gu? : :boolean) (up-path : :string) (up-base-off : :integer) (up-stride : :integer)
   (dn-path : :string) (dn-base-off : :integer) (dn-stride : :integer) (dn-type : :fixnum)
   (pso-gu8 : :fixnum) (pso-dn8 : :fixnum) (pso-gu8b : :fixnum) (pso-dn8b : :fixnum)
   (pso-gu8g : :fixnum) (pso-dn8g : :fixnum)
   (slot-gu-wids : :s32vector) (slot-up-wids : :s32vector) (slot-dn-wids : :s32vector))
  transparent: #t final: #t id: tao3k/kontinuum/runtime/wavefront#pre-wired-slab-layer)

(defstruct pre-wired-expert-slab-driver
  (prog store tenc (gguf-path : :string) (lazy-rev : :list) (lazy-vec : :vector)
   (dense-wids-rev : :list) (dense-bytes : :integer) (unsupported? : :boolean)
   (layers : :vector) (pool : :t) (pso-redk : :fixnum)
   (bk-slot-buf : :fixnum) (bk-slot-cap-u32 : :fixnum)
   (tmp-ids-u32 : :u32vector) (tmp-bks-u32 : :u32vector)
   (work-tape-u8 : :u8vector) (work-tape-cap : :fixnum)
   (wave-epoch : :fixnum) (b1-waves : :fixnum) (batch-waves : :fixnum) (micro-waves : :fixnum)
   (slice-binds : :fixnum) (slice-unbinds : :fixnum) (closed? : :boolean)
   (cert-kind : :symbol) (cert-alpha-q16 : :fixnum) (res-mass-floor-q16 : :fixnum)
   (tmp-ws-f32 : :f32vector) (tmp-out-f32 : :f32vector)
   (hr-zero-w-skipped : :fixnum) (hr-cold-dropped : :fixnum) (hr-rows-pruned : :fixnum)
   (hr-rows-exact : :fixnum) (hr-renorm-writes : :fixnum)
   (staging : :t) (split-up : :t)
   (be-prefill-pruned : :fixnum) (be-env-cap : :fixnum) (be-safe-budget-mib : :fixnum)
   (eg-grouped-waves : :fixnum) (eg-grouped-tiles : :fixnum) (grouped-gemm : :t) (residency-stratum : :t) (shared-chunk-mode? : :boolean)
   (layer-cache : :t) (prefetch-actor : :t) (live-entropy-mbits : :fixnum) (entropy-updates : :fixnum)
   (bt-mcde-active? : :boolean) (clean-mmap-admissible? : :boolean) (sc-min-slots : :fixnum))
  transparent: #t)

(def (pre-wired-expert-slab-driver-create prog store (gguf-path : :string := "")) => pre-wired-expert-slab-driver
  (make-pre-wired-expert-slab-driver
    prog store #f gguf-path '() (make-vector 0 #f) '() 0 #f (make-vector 0 #f) #f
    -1 -1 0 (make-u32vector 512 0) (make-u32vector 1024 +slot-absent-u32+)
    (make-u8vector (* 128 +dev-disp-bytes+) 0) 128 0 0 0 0 0 0 #f
    'zero-ulp-exact 0 +hr-q16-one+ (make-f32vector 512 0.0) (make-f32vector 8 0.0) 0 0 0 0 0
    #f #f 0 0 0 0 0 #f #f #f #f #f -1 0 #f #f 0))

(def (pre-wired-expert-slab-driver-set-live-entropy-mbits! (drv : pre-wired-expert-slab-driver) (h-mbits : :fixnum)) => :void
  (set! (pre-wired-expert-slab-driver-live-entropy-mbits drv) h-mbits)
  (when (fx>= h-mbits 0)
    (set! (pre-wired-expert-slab-driver-entropy-updates drv)
      (fx+ (pre-wired-expert-slab-driver-entropy-updates drv) 1)))
  (void))

(def (pre-wired-expert-slab-driver-set-live-emp-p-milli!
       (drv : pre-wired-expert-slab-driver) (emp-p-milli : :fixnum)) => :void
  (concurrent-table-set! +slab-live-emp-p-milli+ drv (fxmax 0 (fxmin 1000 emp-p-milli)))
  (void))

(def (pre-wired-expert-slab-driver-live-emp-p-milli
       (drv : pre-wired-expert-slab-driver)) => :fixnum
  (:- (concurrent-table-ref +slab-live-emp-p-milli+ drv 0) :fixnum))

(def (pre-wired-expert-slab-driver-set-bt-mcde-active! (drv : pre-wired-expert-slab-driver) (active? : :boolean)) => :void
  (set! (pre-wired-expert-slab-driver-bt-mcde-active? drv) active?)
  (void))

(def (%reset-ind-cooldown-on-relax! (drv : pre-wired-expert-slab-driver)
                                    (old-fl : :fixnum) (new-fl : :fixnum)) => :void
  (when (fx< new-fl old-fl)
    (let* ((stg (pre-wired-expert-slab-driver-staging drv))
           (ind (and (pre-wired-transient-staging? stg)
                     (pre-wired-transient-staging-ind-table (:- stg pre-wired-transient-staging)))))
      (when (expert-slab-ind-table? ind)
        (let ((t (:- ind expert-slab-ind-table)))
          (expert-slab-ind-table-cooldown-left-set! t 0)
          (when (fx< (expert-slab-ind-table-roi-score t) 2)
            (expert-slab-ind-table-roi-score-set! t 2))))))
  (void))

(def (%slab-cert-kind->rank (ck : :symbol)) => :fixnum
  (case ck
    ((bounded-kl) 0)
    ((argmax-invariant) 1)
    (else 2)))

(def (pre-wired-expert-slab-driver-set-caller-floor-rank!
       (drv : pre-wired-expert-slab-driver) (rk : :fixnum)) => :void
  (concurrent-table-set! +slab-caller-floor-rank+ drv (fxmax 0 (fxmin 2 rk)))
  (void))

(def (pre-wired-expert-slab-driver-caller-floor-rank
       (drv : pre-wired-expert-slab-driver)) => :fixnum
  (let ((v (concurrent-table-ref +slab-caller-floor-rank+ drv -1)))
    (if (fx>= v 0)
      (:- v :fixnum)
      (%slab-cert-kind->rank (pre-wired-expert-slab-driver-cert-kind drv)))))

(def (pre-wired-expert-slab-driver-set-certificate!
       (drv : pre-wired-expert-slab-driver) cert
       transient?: (transient? : :boolean := #f)) => :fixnum
  (let* ((old (pre-wired-expert-slab-driver-res-mass-floor-q16 drv))
         (c   (coerce-information-certificate cert))
         (ck  (.@ c kind))
         (aq  (cert-moe-corouting-alpha-q16 c))
         (fl  (cert-residency-mass-floor-q16 c)))
    (set! (pre-wired-expert-slab-driver-cert-kind drv) ck)
    (set! (pre-wired-expert-slab-driver-cert-alpha-q16 drv) aq)
    (set! (pre-wired-expert-slab-driver-res-mass-floor-q16 drv) fl)
    (unless transient?
      (pre-wired-expert-slab-driver-set-caller-floor-rank! drv (%slab-cert-kind->rank ck)))
    (%reset-ind-cooldown-on-relax! drv old fl)
    fl))

(def (pre-wired-expert-slab-driver-set-mass-floor-q16!
       (drv : pre-wired-expert-slab-driver) (floor-q16 : :fixnum)
       transient?: (transient? : :boolean := #f)) => :fixnum
  (let ((old (pre-wired-expert-slab-driver-res-mass-floor-q16 drv))
        (cl  (hr-clamp-floor-q16 floor-q16)))
    (set! (pre-wired-expert-slab-driver-cert-kind drv) (if (fx>= cl +hr-q16-one+) 'zero-ulp-exact 'custom-q16))
    (set! (pre-wired-expert-slab-driver-cert-alpha-q16 drv) (if (fx>= cl +hr-q16-one+) 0 16076))
    (set! (pre-wired-expert-slab-driver-res-mass-floor-q16 drv) cl)
    (unless transient?
      (pre-wired-expert-slab-driver-set-caller-floor-rank! drv (if (fx>= cl +hr-q16-one+) 2 0)))
    (%reset-ind-cooldown-on-relax! drv old cl)
    cl))

(def (%hr-record-stats! (drv : pre-wired-expert-slab-driver)
                        (zw : :fixnum) (cd : :fixnum) (rp : :fixnum) (re : :fixnum)
                        (pfp : :fixnum := 0)) => :void
  (set! (pre-wired-expert-slab-driver-hr-zero-w-skipped drv) (fx+ (pre-wired-expert-slab-driver-hr-zero-w-skipped drv) zw))
  (set! (pre-wired-expert-slab-driver-hr-cold-dropped drv)   (fx+ (pre-wired-expert-slab-driver-hr-cold-dropped drv) cd))
  (set! (pre-wired-expert-slab-driver-hr-rows-pruned drv)    (fx+ (pre-wired-expert-slab-driver-hr-rows-pruned drv) rp))
  (set! (pre-wired-expert-slab-driver-hr-rows-exact drv)     (fx+ (pre-wired-expert-slab-driver-hr-rows-exact drv) re))
  (when (fx> pfp 0) (set! (pre-wired-expert-slab-driver-be-prefill-pruned drv) (fx+ (pre-wired-expert-slab-driver-be-prefill-pruned drv) pfp))) (void))

(def (pre-wired-expert-slab-driver-mass-floor-q16 (drv : pre-wired-expert-slab-driver)) => :fixnum
  (pre-wired-expert-slab-driver-res-mass-floor-q16 drv))

(def (pre-wired-expert-slab-driver-bind-hook (drv : pre-wired-expert-slab-driver))
  (lambda (prog tensor-name)
    (if (not (eq? prog (pre-wired-expert-slab-driver-prog drv)))
      (parameterize ((current-gpu-prog-bind-weight-hook #f)) (gpu-prog-bind-weight! prog tensor-name))
      (let-values (((path off gt nb) (gguf-mmap-store-tensor-span (gpu-program-store prog) tensor-name)))
      (cond
        ((or (not path) (<= nb 0)) -1)
        ((or (%str-suffix? tensor-name "ffn_gate_up_exps.weight")
             (%str-suffix? tensor-name "ffn_gate_exps.weight")
             (%str-suffix? tensor-name "ffn_up_exps.weight")
             (%str-suffix? tensor-name "ffn_down_exps.weight"))
         (let ((dn? (%str-suffix? tensor-name "ffn_down_exps.weight"))
               (fused-gu? (%str-suffix? tensor-name "ffn_gate_up_exps.weight")))
           (unless (cond (dn? (split-dn-dtype-supported? gt))
                         (fused-gu? (or (fx= gt +ggml-type-q4-0+) (fx= gt +ggml-type-q4-k+)))
                         (else (split-gu-dtype-supported? gt)))
             (set! (pre-wired-expert-slab-driver-unsupported? drv) #t)))
         (let* ((idx (length (pre-wired-expert-slab-driver-lazy-rev drv)))
                (rec (vector tensor-name path off gt nb)))
           (set! (pre-wired-expert-slab-driver-lazy-rev drv)
             (cons rec (pre-wired-expert-slab-driver-lazy-rev drv)))
           (fx+ +lazy-expert-wid-base+ idx)))
        (else
         (let ((wid (gpu-prog-bind-file-slice! prog path off nb)))
           (when (fx>= wid 0)
             (gpu-prog-record-weight-dtype! prog wid gt)
             (set! (pre-wired-expert-slab-driver-dense-wids-rev drv)
               (cons wid (pre-wired-expert-slab-driver-dense-wids-rev drv)))
             (set! (pre-wired-expert-slab-driver-dense-bytes drv)
               (+ (pre-wired-expert-slab-driver-dense-bytes drv) nb)))
           wid)))))))

(def (%ensure-work-tape! (drv : pre-wired-expert-slab-driver) (need-recs : :fixnum)) => :u8vector
  (if (fx<= need-recs (pre-wired-expert-slab-driver-work-tape-cap drv))
    (pre-wired-expert-slab-driver-work-tape-u8 drv)
    (let* ((nc (let lp ((c (fxmax 64 (pre-wired-expert-slab-driver-work-tape-cap drv))))
                 (if (fx>= c need-recs) c (lp (fx* c 2)))))
           (nt (make-u8vector (fx* nc +dev-disp-bytes+) 0)))
      (set! (pre-wired-expert-slab-driver-work-tape-u8 drv) nt)
      (set! (pre-wired-expert-slab-driver-work-tape-cap drv) nc)
      nt)))

(def (%ensure-bk-slot-buf! (drv : pre-wired-expert-slab-driver) (need-u32 : :fixnum)) => :void
  (when (fx> need-u32 (pre-wired-expert-slab-driver-bk-slot-cap-u32 drv))
    (let* ((prog (pre-wired-expert-slab-driver-prog drv))
           (old  (pre-wired-expert-slab-driver-bk-slot-buf drv))
           (nc   (let lp ((c (fxmax 4096 (pre-wired-expert-slab-driver-bk-slot-cap-u32 drv))))
                   (if (fx>= c need-u32) c (lp (fx* c 2)))))
           (nb   (gpu-prog-alloc-raw-buf! prog (fx* nc 4) 0)))
      (when (fx< nb 0) (error "pre-wired-expert-slab-driver: bk-slot-buf alloc failed" nc))
      (when (fx>= old 0) (gpu-prog-free-buf! prog old))
      (set! (pre-wired-expert-slab-driver-bk-slot-buf drv) nb)
      (set! (pre-wired-expert-slab-driver-bk-slot-cap-u32 drv) nc)
      (when (fx> nc (u32vector-length (pre-wired-expert-slab-driver-tmp-bks-u32 drv)))
        (set! (pre-wired-expert-slab-driver-tmp-bks-u32 drv) (make-u32vector nc +slot-absent-u32+))))))

(def (%lookup-lazy-tensor (drv : pre-wired-expert-slab-driver) (wid : :fixnum))
  (let* ((v   (pre-wired-expert-slab-driver-lazy-vec drv))
         (idx (fx- wid +lazy-expert-wid-base+)))
    (and (fx>= idx 0) (fx< idx (vector-length v)) (vector-ref v idx))))

(def (%materialize-tier1-binds!
       (drv : pre-wired-expert-slab-driver) (lay : pre-wired-slab-layer)
       (bind-plans : :list) (unbind-slots : :list)
       (is-prefill? : :boolean := #f)) => :void
  (let* ((prog (pre-wired-expert-slab-driver-prog drv))
         (stg  (:- (pre-wired-expert-slab-driver-staging drv) pre-wired-transient-staging))
         (li   (pre-wired-slab-layer-layer-idx lay))
         (gp   (pre-wired-slab-layer-gu-path lay)) (gb (pre-wired-slab-layer-gu-base-off lay)) (gs (pre-wired-slab-layer-gu-stride lay))
         (sp?  (pre-wired-slab-layer-split-gu? lay)) (up (pre-wired-slab-layer-up-path lay)) (ub (pre-wired-slab-layer-up-base-off lay)) (us (pre-wired-slab-layer-up-stride lay))
         (dp   (pre-wired-slab-layer-dn-path lay)) (db (pre-wired-slab-layer-dn-base-off lay)) (ds (pre-wired-slab-layer-dn-stride lay))
         (gwv  (pre-wired-slab-layer-slot-gu-wids lay)) (uwv (pre-wired-slab-layer-slot-up-wids lay)) (dwv (pre-wired-slab-layer-slot-dn-wids lay))
         (lslab (pre-wired-transient-staging-lumi-slab stg)))
    (if (lumi-nocache-slab? lslab)
      (let* ((ls    (:- lslab lumi-nocache-slab))
             (sup-s (pre-wired-expert-slab-driver-split-up drv))
             (q2cap (lumi-nocache-slab-q2-surge-cap ls))
             (q2ok? (and (lumi-nocache-slab-q2-supported? ls) (fx> q2cap 0)))
             (cfrk  (pre-wired-expert-slab-driver-caller-floor-rank drv))
             (ev-old (if (and q2ok? (fx< cfrk 2) (pair? unbind-slots))
                       (map (lambda (slot) (cons slot (lumi-nocache-slab-t1-slot-eid ls li slot))) unbind-slots)
                       '())))
        (for-each
          (lambda (slot)
            (if sp?
              (pre-wired-split-sync-ind-unbind! sup-s prog li slot)
              (pre-wired-transient-sync-ind-unbind! stg prog li slot))
            (set! (pre-wired-expert-slab-driver-slice-unbinds drv)
              (fx+ (pre-wired-expert-slab-driver-slice-unbinds drv) (if sp? 3 2))))
          unbind-slots)
        (when (pair? ev-old)
          (let* ((tel (host-os-detailed-memory-telemetry))
                 (prs (host-memory-telemetry-kernel-pressure-level tel))
                 (swp (host-memory-telemetry-swapout-pages-per-s tel))
                 (seid2 (:- (vector-ref (:- (lumi-nocache-slab-q2-surge-slot-eids ls) :vector) li) :s32vector))
                 (bfn (lambda (l0 e0 ga ua da)
                        (if sp?
                          (pre-wired-split-sync-ind-bind-surge-u64! sup-s prog l0 e0 ga ua da)
                          (pre-wired-transient-sync-ind-bind-surge-u64! stg prog l0 e0 ga da))))
                 (ufn (lambda (l0 e0)
                        (when (fx< (pre-wired-pool-lookup-slot (:- (pre-wired-expert-slab-driver-pool drv) pre-wired-pool-state) l0 e0) 0)
                          (if sp?
                            (pre-wired-split-sync-ind-unbind-eid! sup-s prog l0 e0)
                            (pre-wired-transient-sync-ind-unbind-eid! stg prog l0 e0))))))
            (for-each
              (lambda (pr)
                (let* ((slot    (:- (car pr) :fixnum))
                       (old-eid (:- (cdr pr) :fixnum))
                       (q2-liv  (lumi-nocache-slab-q2-surge-live-at ls li))
                       (in-q4?  (and (fx>= old-eid 0) (fx>= (lumi-nocache-slab-lookup-surge-slot ls li old-eid) 0)))
                       (in-q2?  (and (fx>= old-eid 0) (fx>= (lumi-nocache-slab-lookup-q2-surge-slot ls li old-eid) 0)))
                       (in-mp   (let flp ((ps bind-plans))
                                  (cond ((null? ps) #f)
                                        ((fx= (:- (cdar ps) :fixnum) slot) (car ps))
                                        (else (flp (cdr ps))))))
                       (in-q2s  (if in-mp
                                  (lumi-nocache-slab-lookup-q2-surge-slot ls li (:- (car in-mp) :fixnum))
                                  -1))
                       (fs      (if (fx>= in-q2s 0)
                                  -1
                                  (let flp ((s 0))
                                    (cond ((fx>= s q2cap) -1)
                                          ((fx< (s32vector-ref seid2 s) 0) s)
                                          (else (flp (fx+ s 1)))))))
                       (act     (ewm.pcs-t1-q3-atomic-swap-action
                                  (lumi-nocache-slab-closed? ls) is-prefill? q2ok?
                                  cfrk prs swp (fx>= old-eid 0) in-q4? in-q2?
                                  q2cap q2-liv (fx>= in-q2s 0) (fxmax 0 in-q2s) (fx>= fs 0))))
                  (cond
                    ((fx= act 1)
                     (lumi-nocache-slab-demote-t1-slot-to-q2!
                       ls li slot old-eid in-q2s "t1-swap" ufn bfn))
                    ((fx= act 2)
                     (lumi-nocache-slab-demote-t1-slot-to-q2!
                       ls li slot old-eid fs "t1-spill" ufn bfn)))))
              ev-old)))
        (when (pair? unbind-slots)
          (lumi-nocache-slab-record-evicts! ls (length unbind-slots)))
        (when (pair? bind-plans)
          (let* ((rlayer  (pre-wired-transient-staging-ring-slot-layer stg))
                 (reid    (pre-wired-transient-staging-ring-slot-eid stg))
                 (rinf    (pre-wired-transient-staging-ring-slot-inflight stg))
                 (rle2s   (pre-wired-transient-staging-ring-le2s stg))
                 (rle2-li (and (fx>= li 0) (fx< li (vector-length rle2s))
                               (:- (vector-ref rle2s li) :s32vector)))
                 (sc      (pre-wired-transient-staging-stage-cap stg))
                 (sgu     (pre-wired-transient-staging-stage-gu-buf stg))
                 (sup-b   (if (and sp? (pre-wired-split-up-staging? sup-s))
                            (pre-wired-split-up-staging-stage-up-buf (:- sup-s pre-wired-split-up-staging)) -1))
                 (sdn     (pre-wired-transient-staging-stage-dn-buf stg))
                 (t2-gs   (pre-wired-transient-staging-gu-stride stg))
                 (t2-us   (if (and sp? (pre-wired-split-up-staging? sup-s))
                            (pre-wired-split-up-staging-up-stride (:- sup-s pre-wired-split-up-staging)) 0))
                 (t2-ds   (pre-wired-transient-staging-dn-stride stg))
                 (nvme-plans '()))
            (for-each
              (lambda (mp)
                (let* ((eid  (:- (car mp) :fixnum))
                       (slot (:- (cdr mp) :fixnum))
                       (q4s  (lumi-nocache-slab-lookup-surge-slot ls li eid))
                       (t2s  (if (and rle2-li (fx>= eid 0) (fx< eid (s32vector-length rle2-li)))
                               (s32vector-ref rle2-li eid) -1))
                       (t2ok? (and (fx>= t2s 0) (fx< t2s sc)
                                   (fx= (u8vector-ref rinf t2s) 0)
                                   (fx= (s32vector-ref rlayer t2s) li)
                                   (fx= (s32vector-ref reid t2s) eid)))
                       (src  (ewm.aqs-t1-promote-source t2ok? (fx>= q4s 0))))
                  (cond
                    ((fx= src 2)
                     (lumi-nocache-slab-blit-q4-surge-to-t1! ls li slot q4s eid))
                    ((fx= src 1)
                     (lumi-nocache-slab-blit-t2-to-t1! ls li slot sgu sup-b sdn t2s t2-gs t2-us t2-ds eid))
                    (else
                     (set! nvme-plans (cons mp nvme-plans))))))
              bind-plans)
            (when (pair? nvme-plans)
              (lumi-nocache-slab-load-plans! ls li gb ub db (reverse nvme-plans)))
            (for-each
              (lambda (mp)
                (let ((eid (car mp)) (slot (cdr mp)))
                  (lumi-nocache-slab-evict-q2-eid! ls li eid #f)
                  (let-values (((ga ua da) (lumi-nocache-slab-slot-gpu-addrs ls li slot)))
                    (if sp?
                      (pre-wired-split-sync-ind-bind-u64! sup-s prog li slot eid ga ua da)
                      (pre-wired-transient-sync-ind-bind-u64! stg prog li slot eid ga da)))
                  (set! (pre-wired-expert-slab-driver-slice-binds drv)
                    (fx+ (pre-wired-expert-slab-driver-slice-binds drv) (if sp? 3 2)))))
              bind-plans)))
        (when (or (pair? bind-plans) (pair? unbind-slots))
          (pre-wired-transient-set-min-live-per-layer!
            stg (lumi-nocache-slab-min-total-live
                  ls (lambda (l) (pre-wired-transient-layer-live-hot stg l))))))
      (begin
        (for-each
          (lambda (slot)
            (if sp? (pre-wired-split-sync-ind-unbind! (pre-wired-expert-slab-driver-split-up drv) prog li slot) (pre-wired-transient-sync-ind-unbind! stg prog li slot))
            (let ((ogw (s32vector-ref gwv slot)) (ouw (if sp? (s32vector-ref uwv slot) -1)) (odw (s32vector-ref dwv slot)))
              (when (fx>= ogw 0) (gpu-prog-unbind-weight-slice! prog ogw) (s32vector-set! gwv slot -1) (set! (pre-wired-expert-slab-driver-slice-unbinds drv) (fx+ (pre-wired-expert-slab-driver-slice-unbinds drv) 1)))
              (when (fx>= ouw 0) (gpu-prog-unbind-weight-slice! prog ouw) (s32vector-set! uwv slot -1) (set! (pre-wired-expert-slab-driver-slice-unbinds drv) (fx+ (pre-wired-expert-slab-driver-slice-unbinds drv) 1)))
              (when (fx>= odw 0) (gpu-prog-unbind-weight-slice! prog odw) (s32vector-set! dwv slot -1) (set! (pre-wired-expert-slab-driver-slice-unbinds drv) (fx+ (pre-wired-expert-slab-driver-slice-unbinds drv) 1)))))
          unbind-slots)
        (let ((bfn (if (pre-wired-expert-slab-driver-shared-chunk-mode? drv) gpu-prog-bind-file-shared-slice! gpu-prog-bind-file-slice!))
              (adv-t1? (not (pre-wired-expert-slab-driver-shared-chunk-mode? drv))))
          (for-each
            (lambda (mp)
              (let* ((eid  (car mp)) (slot (cdr mp))
                     (goff (+ gb (* eid gs)))
                     (uoff (+ ub (* eid us)))
                     (doff (+ db (* eid ds)))
                     (gwid (bfn prog gp goff gs))
                     (uwid (if sp? (bfn prog up uoff us) 0))
                     (dwid (bfn prog dp doff ds)))
                (when (or (fx< gwid 0) (fx< uwid 0) (fx< dwid 0))
                  (when (fx>= gwid 0) (gpu-prog-unbind-weight-slice! prog gwid))
                  (when (and sp? (fx>= uwid 0)) (gpu-prog-unbind-weight-slice! prog uwid))
                  (when (fx>= dwid 0) (gpu-prog-unbind-weight-slice! prog dwid))
                  (error "pre-wired-expert-slab-driver: zero-copy bind failed" li eid slot gwid uwid dwid))
                (when adv-t1?
                  (gpu-prog-advise-file-range! prog gp goff gs)
                  (when sp? (gpu-prog-advise-file-range! prog up uoff us))
                  (gpu-prog-advise-file-range! prog dp doff ds))
                (s32vector-set! gwv slot gwid) (when sp? (s32vector-set! uwv slot uwid)) (s32vector-set! dwv slot dwid)
                (if sp? (pre-wired-split-sync-ind-bind! (pre-wired-expert-slab-driver-split-up drv) prog li slot eid gwid uwid dwid) (pre-wired-transient-sync-ind-bind! stg prog li slot eid gwid dwid))
                (set! (pre-wired-expert-slab-driver-slice-binds drv) (fx+ (pre-wired-expert-slab-driver-slice-binds drv) (if sp? 3 2)))))
            bind-plans))))
    (when (and (or (pair? bind-plans) (pair? unbind-slots))
               (fx>= (pre-wired-pool-layer-cap (:- (pre-wired-expert-slab-driver-pool drv) pre-wired-pool-state) li)
                     (pre-wired-slab-layer-n-experts lay))
               (wave-layer-residency-cache? (pre-wired-expert-slab-driver-layer-cache drv)))
      (wave-layer-residency-cache-invalidate-layer!
        (:- (pre-wired-expert-slab-driver-layer-cache drv) wave-layer-residency-cache) li)))
  (void))

(def (pre-wired-expert-slab-driver-materialize-tier1-binds! drv lay bind-plans unbind-slots) => :void
  (%materialize-tier1-binds! drv lay bind-plans unbind-slots))
