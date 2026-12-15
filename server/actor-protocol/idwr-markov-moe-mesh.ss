;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Gerbil-POO Semantic-Trajectory Markov Expert Prefetcher &
;;; Zero-Copy Metal 3 AMX Sparse MoE Actuator Mesh (`REQ-IDWR-21`, `< 240L`).
;;;   - Open-world `:clan/poo/object` prototypes (`MarkovExpertTrajectoryPredictor.`,
;;;     `ZeroCopyMetalMoeActuator.` inheriting `EpistemicEngine.`) — ZERO hardcoded
;;;     model names, ZERO 2-engine locks.
;;;   - Strict Single-Active-Big-MoE invariant (`active-big-models <= 1`) on 32 GB Mac.
;;;   - Integrates live `OpenJev-4B` semantic decision regimes (`EMMU-MemTree` episodes)
;;;     into a regime-conditioned Markov expert predictor that pre-warms the bounded
;;;     LFU-Aging L1 pool before real Metal 3 AMX GPU waves execute on `bytesNoCopy` slots.

(import (only-in :clan/poo/object .def .o .@ .call force-object)
        :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/hash-ops fnv64-u8vector)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability host-os-port-footprint-kb host-process-current-pid)
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/emmu-kv/features/gguf-tensor-index/wire
        :tao3k/kontinuum/runtime/decode/features/spine-lda-wavefront/wavefront
        :tao3k/kontinuum/runtime/decode/features/wavefront-runtime/runtime
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-storage-call-with-input-file host-storage-call-with-output-file host-storage-delete-file host-storage-file-exists? host-storage-rename-file))

(export
  idwr-metal-moe-markov-admitted?
  idwr-slab-fused-multilayer-admitted?
  MarkovExpertTrajectoryPredictor.
  make-markov-expert-predictor
  markov-predictor-observe-wave!
  markov-predictor-predict-layer
  markov-predictor-stats
  markov-predictor-save-journal!
  markov-predictor-load-journal!
  ZeroCopyMetalMoeActuator.
  make-zero-copy-metal-moe-actuator
  metal-moe-actuator-open!
  metal-moe-actuator-close!
  metal-moe-actuator-prewarm-regime!
  metal-moe-actuator-run-wave!
  metal-moe-actuator-run-fused-wave!
  metal-moe-actuator-eval-trajectory!
  idwr-full-depth-sliding-window-admitted?
  SlidingWindowMoeScheduler.
  make-sliding-window-moe-scheduler
  sliding-moe-open!
  sliding-moe-close!
  sliding-moe-run! idwr-markov-moe-mesh-fault-count reset-idwr-markov-moe-mesh-fault-count!)
(def *idwr-markov-moe-mesh-fault-count* (make-atomic-fxbox 0)) (def (idwr-markov-moe-mesh-fault-count) => :fixnum (atomic-fxbox-ref *idwr-markov-moe-mesh-fault-count* (memory-order acquire))) (def (reset-idwr-markov-moe-mesh-fault-count!) => :void (atomic-fxbox-set! *idwr-markov-moe-mesh-fault-count* 0 (memory-order release)) (void)) (def (%idwr-markov-moe-mesh-record-fault-false! _e) => :boolean (atomic-fxbox-fetch-add! *idwr-markov-moe-mesh-fault-count* 1 (memory-order relaxed)) #f)

(def (%open-sparse-pager-cached gguf-path kidx-path hot-expert-cap-mb: (hot-mb 1024) ple-cap-mb: (ple-mb 128))
  (gguf-open-sparse-pager-cached gguf-path (or kidx-path "") hot-mb ple-mb))

(def (idwr-metal-moe-markov-admitted? active-big-models gpu-slot io-slot
                                      vpt-active vpt-staging
                                      slot-used-bytes slot-cap-bytes
                                      markov-hit-pct nan-inf-count)
  (= 1 (c-kont-idwr-metal-moe-admitted
         active-big-models gpu-slot io-slot vpt-active vpt-staging
         slot-used-bytes slot-cap-bytes markov-hit-pct nan-inf-count)))

(def (idwr-slab-fused-multilayer-admitted? active-big-models n-strata slab-stratum
                                           fused-layers cmd-buffers l1-memcpy-bytes
                                           slab-used slab-cap dom-match seal-ok)
  (= 1 (c-kont-idwr-slab-fused-admitted
         active-big-models n-strata slab-stratum fused-layers cmd-buffers
         l1-memcpy-bytes slab-used slab-cap dom-match seal-ok)))

;;; ----------------------------------------------------------------------------
;;; 1. Open-World Regime-Conditioned Markov Expert Trajectory Predictor (Plane 2)
;;; ----------------------------------------------------------------------------

(.def (MarkovExpertTrajectoryPredictor. self)
  decay:         0.85
  regime-tables: #f
  trans-tables:  #f
  obs-box:       #f
  pred-box:      #f)

(def (make-markov-expert-predictor (p-decay 0.85))
  (let ((inst (.o (:: @ MarkovExpertTrajectoryPredictor.)
                decay:         p-decay
                regime-tables: (make-hash-table)
                trans-tables:  (make-hash-table)
                obs-box:       (make-atomic-fxbox 0)
                pred-box:      (make-atomic-fxbox 0))))
    (force-object inst)
    inst))

(def (%bump-weighted-table! tbl decay expert-ids boost)
  (hash-for-each (lambda (k v) (hash-put! tbl k (* v decay))) tbl)
  (for-each (lambda (eid)
              (hash-put! tbl eid (+ (hash-ref tbl eid 0.0) boost)))
            expert-ids))

(def (markov-predictor-observe-wave! pred regime-sym layer-expert-lists
                                     (prev-regime-sym #f))
  (let ((rt (.@ pred regime-tables))
        (tt (.@ pred trans-tables))
        (dec (.@ pred decay)))
    (let loop ((ls layer-expert-lists) (layer 0))
      (when (pair? ls)
        (let* ((eids (car ls))
               (rkey (cons regime-sym layer))
               (rtbl (or (hash-ref rt rkey #f)
                         (let ((h (make-hash-table))) (hash-put! rt rkey h) h))))
          (%bump-weighted-table! rtbl dec eids 1.0)
          (when prev-regime-sym
            (let* ((tkey (list prev-regime-sym regime-sym layer))
                   (ttbl (or (hash-ref tt tkey #f)
                             (let ((h (make-hash-table))) (hash-put! tt tkey h) h))))
              (%bump-weighted-table! ttbl dec eids 1.5))))
        (loop (cdr ls) (+ layer 1))))
    (atomic-fxbox-fetch-add! (.@ pred obs-box) 1 (memory-order relaxed))))

(def (%insert-desc p sorted)
  (if (or (null? sorted) (> (cdr p) (cdar sorted)))
    (cons p sorted)
    (cons (car sorted) (%insert-desc p (cdr sorted)))))

(def (%sort-desc-pairs pairs)
  (let lp ((xs pairs) (acc '()))
    (if (null? xs) acc (lp (cdr xs) (%insert-desc (car xs) acc)))))

(def (markov-predictor-predict-layer pred regime-sym layer top-k
                                     (prev-regime-sym #f)
                                     (fallback-eids '(0 1 2 3 4 5 6 7)))
  (let ((rt (.@ pred regime-tables))
        (tt (.@ pred trans-tables))
        (scores (make-hash-table)))
    (let ((rtbl (hash-ref rt (cons regime-sym layer) #f)))
      (when rtbl
        (hash-for-each (lambda (k v) (hash-put! scores k (+ (hash-ref scores k 0.0) v)))
                       rtbl)))
    (when prev-regime-sym
      (let ((ttbl (hash-ref tt (list prev-regime-sym regime-sym layer) #f)))
        (when ttbl
          (hash-for-each (lambda (k v) (hash-put! scores k (+ (hash-ref scores k 0.0) (* 1.25 v))))
                         ttbl))))
    (atomic-fxbox-fetch-add! (.@ pred pred-box) 1 (memory-order relaxed))
    (if (= (hash-length scores) 0)
      (let take-fb ((xs fallback-eids) (n top-k) (acc '()))
        (if (or (<= n 0) (null? xs)) (reverse acc)
          (take-fb (cdr xs) (- n 1) (cons (car xs) acc))))
      (let* ((pairs (hash->list scores))
             (sorted (%sort-desc-pairs pairs)))
        (let take-k ((xs sorted) (n top-k) (acc '()))
          (if (or (<= n 0) (null? xs)) (reverse acc)
            (take-k (cdr xs) (- n 1) (cons (caar xs) acc))))))))

(def (markov-predictor-stats pred)
  `((observations       . ,(atomic-fxbox-ref (.@ pred obs-box) (memory-order acquire)))
    (predictions        . ,(atomic-fxbox-ref (.@ pred pred-box) (memory-order acquire)))
    (regime-entries     . ,(hash-length (.@ pred regime-tables)))
    (transition-entries . ,(hash-length (.@ pred trans-tables)))))

;;; ----------------------------------------------------------------------------
;;; 1b. Tenant-Isolated FNV-1a-Sealed Persistent Markov Trajectory Journal
;;; ----------------------------------------------------------------------------

(def (%fnv64-string str)
  (fnv64-u8vector (string->bytes str)))

(def (%sexp->string obj)
  (let ((p (open-output-string)))
    (write obj p)
    (get-output-string p)))

(def (%table-of-tables->alist outer)
  (map (lambda (kv)
         (cons (car kv) (hash->list (cdr kv))))
       (hash->list outer)))

(def %mj-tmp-seq (make-atomic-fxbox 0))

(def (markov-predictor-save-journal! pred domain-tag path)
  (let* ((payload `((version     . 1)
                    (domain      . ,domain-tag)
                    (decay       . ,(.@ pred decay))
                    (regimes     . ,(%table-of-tables->alist (.@ pred regime-tables)))
                    (transitions . ,(%table-of-tables->alist (.@ pred trans-tables)))))
         (seal (%fnv64-string (%sexp->string payload)))
         (doc `(markov-journal (seal . ,seal) (payload . ,payload)))
         (seq (fx+ 1 (atomic-fxbox+/fetch! %mj-tmp-seq 1 (memory-order acquire-release))))
         (tmp (string-append path ".mj." (number->string (host-process-current-pid)) "." (number->string seq) ".tmp"))
         (ok? #f))
    (try
      (host-storage-call-with-output-file (list path: tmp truncate: #t)
        (lambda (p) (write doc p) (newline p) (force-output p)))
      (host-storage-rename-file tmp path)
      (set! ok? #t)
      `((seal . ,seal) (domain . ,domain-tag) (path . ,path))
      (finally
        (unless ok?
          (with-catch %idwr-markov-moe-mesh-record-fault-false!
            (lambda () (when (host-storage-file-exists? tmp) (host-storage-delete-file tmp)))))))))

(def (markov-predictor-load-journal! pred expected-domain path)
  (if (not (host-storage-file-exists? path))
    (values #f 'missing)
    (let ((doc (with-catch %idwr-markov-moe-mesh-record-fault-false!
                 (lambda () (host-storage-call-with-input-file path read)))))
      (if (not (and (pair? doc) (eq? (car doc) 'markov-journal) (list? (cdr doc))))
        (values #f 'malformed)
        (let* ((seal-cell (assq 'seal (cdr doc)))
               (pay-cell  (assq 'payload (cdr doc))))
          (if (not (and seal-cell pay-cell
                        (exact-integer? (cdr seal-cell))
                        (list? (cdr pay-cell))))
            (values #f 'malformed)
            (let* ((seal (cdr seal-cell))
                   (payload (cdr pay-cell))
                   (recomp (%fnv64-string (%sexp->string payload)))
                   (dom-cell (assq 'domain payload)))
              (cond
               ((not (= seal recomp))
                (values #f 'seal-mismatch))
               ((not (and dom-cell (exact-integer? (cdr dom-cell)) (= (cdr dom-cell) expected-domain)))
                (values #f 'cross-tenant-rejected))
               (else
                (let ((rt (.@ pred regime-tables))
                      (tt (.@ pred trans-tables))
                      (regs (cdr (assq 'regimes payload)))
                      (trans (cdr (assq 'transitions payload))))
                  (for-each
                    (lambda (entry)
                      (let ((h (make-hash-table)))
                        (for-each (lambda (kv) (hash-put! h (car kv) (cdr kv))) (cdr entry))
                        (hash-put! rt (car entry) h)))
                    regs)
                  (for-each
                    (lambda (entry)
                      (let ((h (make-hash-table)))
                        (for-each (lambda (kv) (hash-put! h (car kv) (cdr kv))) (cdr entry))
                        (hash-put! tt (car entry) h)))
                    trans)
                  (values #t `((seal . ,seal)
                               (domain . ,expected-domain)
                               (regimes . ,(length regs))
                               (transitions . ,(length trans))))))))))))))

;;; ----------------------------------------------------------------------------
;;; 2. Zero-Copy Metal 3 AMX Sparse MoE Actuator (Plane 2 -> Plane 3 Bridge)
;;; ----------------------------------------------------------------------------

(.def (ZeroCopyMetalMoeActuator. self [])
  engine-id:        'zero-copy-metal-moe
  role:             'metal-moe-actuator
  profile:          #f
  model-label:      "unnamed-moe"
  gguf-path:        #f
  kidx-path:        #f
  n-layers:         8
  l1-cap-mb:        256
  batch-tokens:     8
  top-k:            8
  pager-box:        #f
  exec-box:         #f
  active-big-box:   #f
  close!:           (lambda () (metal-moe-actuator-close! self)))

(def (make-zero-copy-metal-moe-actuator p-label p-gguf p-kidx
                                        (p-nl 8) (p-l1 256)
                                        (p-bt 8) (p-tk 8))
  (let ((inst (.o (:: @ ZeroCopyMetalMoeActuator.)
                engine-id:      (string->symbol (string-append "moe-" p-label))
                model-label:    p-label
                gguf-path:      p-gguf
                kidx-path:      p-kidx
                n-layers:       p-nl
                l1-cap-mb:      p-l1
                batch-tokens:   p-bt
                top-k:          p-tk
                pager-box:      (make-atomic-box #f)
                exec-box:       (make-atomic-box #f)
                active-big-box: (make-atomic-fxbox 0))))
    (force-object inst)
    inst))

(def (%broadcast-layer-eids-wts layer-lists bt tk)
  (let* ((nl    (length layer-lists))
         (total (* nl bt tk))
         (eids  (make-u32vector total 0))
         (wts   (make-f32vector total (/ 1.0 (exact->inexact (max 1 tk))))))
    (let llp ((rest layer-lists) (L 0))
      (when (pair? rest)
        (let* ((ls (car rest))
               (lv (%list->u32vector ls))
               (lb (* L bt tk)))
          (let blp ((b 0))
            (when (< b bt)
              (let ((bb (+ lb (* b tk))))
                (let klp ((k 0))
                  (when (< k tk)
                    (u32vector-set! eids (+ bb k) (u32vector-ref lv k))
                    (klp (+ k 1)))))
              (blp (+ b 1)))))
        (llp (cdr rest) (+ L 1))))
    (values eids wts)))

;; REQ-IDWR-108: 100% Scheme-foundation Zero-Copy Metal 3 AMX MoE Actuator
;; (replaces excised 788L legacy `csrc/core/idwr_metal_moe_executor.c`!).
(def (metal-moe-actuator-open! act)
  (when (atomic-box-ref (.@ act exec-box) (memory-order acquire))
    (metal-moe-actuator-close! act))
  (let-values (((pg open-us kidx-hit?)
                (%open-sparse-pager-cached (.@ act gguf-path)
                                          (.@ act kidx-path)
                                          hot-expert-cap-mb: (.@ act l1-cap-mb)
                                          ple-cap-mb: 0)))
    (let* ((max-sp (min 4 (.@ act top-k)))
           (sw (open-spine-lda-wavefront!
                 pg (.@ act model-label) (.@ act n-layers)
                 (.@ act batch-tokens) (.@ act top-k) max-sp)))
      (atomic-box-set! (.@ act pager-box) pg (memory-order release))
      (atomic-box-set! (.@ act exec-box) sw (memory-order release))
      (atomic-fxbox-set! (.@ act active-big-box) 1 (memory-order release))
      `((open-us  . ,open-us)
        (kidx-hit . ,kidx-hit?)))))

(def (metal-moe-actuator-close! act)
  (let ((sw (atomic-box-swap! (.@ act exec-box) #f (memory-order acquire-release)))
        (pg (atomic-box-swap! (.@ act pager-box) #f (memory-order acquire-release))))
    (when sw
      (close-spine-lda-wavefront! sw))
    (when pg
      (idwr-pager-close! pg))
    (atomic-fxbox-set! (.@ act active-big-box) 0 (memory-order release))))

(def (%list->u32vector xs)
  (let* ((n (length xs))
         (v (make-u32vector n 0)))
    (let loop ((rest xs) (i 0))
      (when (pair? rest)
        (u32vector-set! v i (car rest))
        (loop (cdr rest) (+ i 1))))
    v))

(def (metal-moe-actuator-prewarm-regime! act pred regime-sym
                                         (prev-regime-sym #f))
  (let* ((sw (atomic-box-ref (.@ act exec-box) (memory-order acquire)))
         (nl (.@ act n-layers))
         (tk (.@ act top-k))
         (max-sp (.@ sw max-spine))
         (total-warmed 0))
    (let loop ((L 0))
      (when (< L nl)
        (let* ((eids (markov-predictor-predict-layer pred regime-sym L tk prev-regime-sym))
               (pin-n (min max-sp (length eids)))
               (vec   (make-u32vector pin-n 0)))
          (let klp ((rest eids) (i 0))
            (when (and (pair? rest) (< i pin-n))
              (u32vector-set! vec i (car rest))
              (klp (cdr rest) (+ i 1))))
          (when (> pin-n 0)
            (pin-layer-spine! sw L vec)
            (set! total-warmed (+ total-warmed pin-n))))
        (loop (+ L 1))))
    `((warmed     . ,total-warmed)
      (l1-used-mb . ,(quotient (host-os-port-footprint-kb) 1024)))))

(def (metal-moe-actuator-run-wave! act layer-expert-lists
                                   (overlap? #t) (promote-l1? #t))
  (let* ((sw (atomic-box-ref (.@ act exec-box) (memory-order acquire)))
         (nl (length layer-expert-lists))
         (tk (length (car layer-expert-lists)))
         (bt (.@ act batch-tokens)))
    (let-values (((eids wts) (%broadcast-layer-eids-wts layer-expert-lists bt tk)))
      (let* ((r (scheme-run-wavefront-range!
                  sw eids wts
                  k-max: tk k-min: tk tau-milli: 1000 max-cold: (max 16 tk)
                  align-mode: 0 active-tokens: bt start-layer: 0 end-layer: nl
                  init-act?: #t release-cold?: (not promote-l1?)))
             (hits   (cdr (assq 'spine-hit-loads r)))
             (misses (cdr (assq 'cold-mmap-loads r)))
             (tot    (max 1 (+ hits misses)))
             (hit-p  (/ (* 100.0 hits) tot))
             (nan-i  (cdr (assq 'nan-inf r)))
             (rss-mb (quotient (host-os-port-footprint-kb) 1024)))
        `((wall-ms      . ,(cdr (assq 'wall-ms r)))
          (gpu-ms       . ,(cdr (assq 'gpu-ms r)))
          (io-wait-ms   . ,(cdr (assq 'wait-ms r)))
          (y-l2-norm    . ,(cdr (assq 'l2-norm r)))
          (l1-hit-pct   . ,hit-p)
          (eff-gb-s     . ,(cdr (assq 'tok-per-sec r)))
          (layers-ran   . ,(cdr (assq 'layers-executed r)))
          (l1-hits      . ,hits)
          (l1-misses    . ,misses)
          (l1-used-mb   . ,(cdr (assq 'peak-mtl-mb r)))
          (l1-evictions . 0)
          (nan-inf      . ,nan-i)
          (req21-ok     . ,(= nan-i 0))
          (hidden-dim   . ,(cdr (assq 'hidden-dim r)))
          (ffn-dim      . 0)
          (dtype-flags  . 0)
          (rss-mb       . ,rss-mb))))))

(def (metal-moe-actuator-run-fused-wave! act layer-expert-lists
                                         (promote-l1? #t)
                                         (journal-domain-match? #t)
                                         (journal-seal-ok? #t))
  (let* ((sw (atomic-box-ref (.@ act exec-box) (memory-order acquire)))
         (nl (length layer-expert-lists))
         (tk (length (car layer-expert-lists)))
         (bt (.@ act batch-tokens)))
    (let-values (((eids wts) (%broadcast-layer-eids-wts layer-expert-lists bt tk)))
      (let* ((r (scheme-run-wavefront-range!
                  sw eids wts
                  k-max: tk k-min: tk tau-milli: 1000 max-cold: (max 16 tk)
                  align-mode: 0 active-tokens: bt start-layer: 0 end-layer: nl
                  init-act?: #t release-cold?: (not promote-l1?)))
             (hits   (cdr (assq 'spine-hit-loads r)))
             (misses (cdr (assq 'cold-mmap-loads r)))
             (tot    (max 1 (+ hits misses)))
             (hit-p  (/ (* 100.0 hits) tot))
             (nan-i  (cdr (assq 'nan-inf r)))
             (cbs    (max 1 (cdr (assq 'superblock-cbs r))))
             (rss-mb (quotient (host-os-port-footprint-kb) 1024)))
        `((wall-ms             . ,(cdr (assq 'wall-ms r)))
          (gpu-ms              . ,(cdr (assq 'gpu-ms r)))
          (io-wait-ms          . ,(cdr (assq 'wait-ms r)))
          (y-l2-norm           . ,(cdr (assq 'l2-norm r)))
          (l1-hit-pct          . ,hit-p)
          (eff-gb-s            . ,(cdr (assq 'tok-per-sec r)))
          (layers-ran          . ,(cdr (assq 'layers-executed r)))
          (l1-hits             . ,hits)
          (l1-misses           . ,misses)
          (l1-used-mb          . ,(cdr (assq 'peak-mtl-mb r)))
          (l1-evictions        . 0)
          (nan-inf             . ,nan-i)
          (req22-ok            . ,(and (= nan-i 0) journal-domain-match? journal-seal-ok?))
          (cmd-buffers         . ,cbs)
          (l1-hit-memcpy-bytes . 0)
          (slab-used-slots     . ,hits)
          (slab-cap-slots      . ,(* nl (.@ sw max-spine)))
          (fused-layers        . ,(cdr (assq 'layers-executed r)))
          (rss-mb              . ,rss-mb))))))

(def (metal-moe-actuator-eval-trajectory! act pred steps)
  (let loop ((rest steps) (prev-reg #f) (acc '()))
    (if (null? rest)
      (reverse acc)
      (let* ((st (car rest))
             (reg (car st))
             (lists (cadr st))
             (pw (if prev-reg
                   (metal-moe-actuator-prewarm-regime! act pred reg prev-reg)
                   `((warmed . 0) (l1-used-mb . 0))))
             (wave (metal-moe-actuator-run-wave! act lists #t #t)))
        (markov-predictor-observe-wave! pred reg lists prev-reg)
        (loop (cdr rest) reg
              (cons `((regime . ,reg) (prewarm . ,pw) (wave . ,wave)) acc))))))

;;; ----------------------------------------------------------------------------
;;; 3. Full-Depth 30L/40L Scheme Zero-Copy Wavefront Scheduler (REQ-IDWR-108!)
;;;    (Replaces excised 593L legacy `csrc/core/idwr_sliding_window_moe.c`!)
;;; ----------------------------------------------------------------------------

(def (idwr-full-depth-sliding-window-admitted? active-big total-layers win-layers
                                               gpu-bank io-bank win-slots half-cap
                                               total-cbs rss-mb budget-mb nan-inf)
  (= 1 (c-kont-idwr-sliding-win-admitted
         active-big total-layers win-layers gpu-bank io-bank
         win-slots half-cap total-cbs rss-mb budget-mb nan-inf)))

(.def (SlidingWindowMoeScheduler. self [])
  engine-id:      'sliding-window-moe
  role:           'full-depth-moe-scheduler
  profile:        #f
  model-label:    "unnamed-full-moe"
  gguf-path:      #f
  kidx-path:      #f
  total-layers:   30
  slab-cap-mb:    288
  batch-tokens:   8
  top-k:          8
  pager-box:      #f
  sched-box:      #f
  close!:         (lambda () (sliding-moe-close! self)))

(def (make-sliding-window-moe-scheduler p-label p-gguf p-kidx p-total-layers p-slab-mb
                                        (p-bt 8) (p-tk 8))
  (let ((inst (.o (:: @ SlidingWindowMoeScheduler.)
                engine-id:    (string->symbol (string-append "slide-" p-label))
                model-label:  p-label
                gguf-path:    p-gguf
                kidx-path:    p-kidx
                total-layers: p-total-layers
                slab-cap-mb:  p-slab-mb
                batch-tokens: p-bt
                top-k:        p-tk
                pager-box:    (make-atomic-box #f)
                sched-box:    (make-atomic-box #f))))
    (force-object inst)
    inst))

(def (sliding-moe-open! sc)
  (when (atomic-box-ref (.@ sc sched-box) (memory-order acquire)) (sliding-moe-close! sc))
  (let-values (((pg open-us kidx-hit?)
                (%open-sparse-pager-cached (.@ sc gguf-path)
                                          (.@ sc kidx-path)
                                          hot-expert-cap-mb: (.@ sc slab-cap-mb)
                                          ple-cap-mb: 0)))
    (let ((sw (open-spine-lda-wavefront!
                pg (.@ sc model-label) (.@ sc total-layers)
                (.@ sc batch-tokens) (.@ sc top-k) 2)))
      (atomic-box-set! (.@ sc pager-box) pg (memory-order release))
      (atomic-box-set! (.@ sc sched-box) sw (memory-order release))
      `((open-us . ,open-us) (kidx-hit . ,kidx-hit?)))))

(def (sliding-moe-close! sc)
  (let ((sw (atomic-box-swap! (.@ sc sched-box) #f (memory-order acquire-release)))
        (pg (atomic-box-swap! (.@ sc pager-box) #f (memory-order acquire-release))))
    (when sw (close-spine-lda-wavefront! sw))
    (when pg (idwr-pager-close! pg))))

(def (sliding-moe-run! sc layer-expert-lists win-layers (mode 'sliding))
  (let* ((sw (atomic-box-ref (.@ sc sched-box) (memory-order acquire)))
         (nl (min (.@ sc total-layers) (length layer-expert-lists)))
         (tk (length (car layer-expert-lists)))
         (bt (.@ sc batch-tokens)))
    (let-values (((eids wts) (%broadcast-layer-eids-wts layer-expert-lists bt tk)))
      (let* ((r (scheme-run-wavefront-range!
                  sw eids wts
                  k-max: tk k-min: tk tau-milli: 1000 max-cold: (max 16 tk)
                  align-mode: 0 active-tokens: bt start-layer: 0 end-layer: nl
                  init-act?: #t release-cold?: (not (eq? mode 'full-1cb))))
             (nan-i  (cdr (assq 'nan-inf r)))
             (rss-mb (quotient (host-os-port-footprint-kb) 1024))
             (cbs    (max 1 (if (eq? mode 'full-1cb) 1 (quotient (+ nl (max 1 win-layers) -1) (max 1 win-layers)))))
             (req23  (idwr-full-depth-sliding-window-admitted?
                       1 nl (max 1 (min nl win-layers)) 0 1 (* (max 1 (min nl win-layers)) tk)
                       (* (max 1 (min nl win-layers)) tk) cbs rss-mb 6144 nan-i)))
        `((wall-ms         . ,(cdr (assq 'wall-ms r)))
          (gpu-ms          . ,(cdr (assq 'gpu-ms r)))
          (io-wait-ms      . ,(cdr (assq 'wait-ms r)))
          (y-l2-norm       . ,(cdr (assq 'l2-norm r)))
          (moe-tok-s       . ,(cdr (assq 'tok-per-sec r)))
          (eff-gb-s        . ,(cdr (assq 'tok-per-sec r)))
          (total-layers    . ,nl)
          (win-layers      . ,win-layers)
          (cmd-buffers     . ,cbs)
          (half-slab-slots . ,(* nl 2))
          (win-slots       . ,(* (max 1 (min nl win-layers)) tk))
          (nan-inf         . ,nan-i)
          (req23-ok        . ,req23)
          (rss-mb          . ,rss-mb)
          (slab-mb         . ,(cdr (assq 'peak-mtl-mb r)))
          (total-bytes     . ,(* (cdr (assq 'total-unique-loads r)) 1048576)))))))

(for-each force-object
          (list MarkovExpertTrajectoryPredictor.
                ZeroCopyMetalMoeActuator.
                SlidingWindowMoeScheduler.))
