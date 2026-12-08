;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Zero-FFI High-Performance Bigram-Indexed Lineage-Shared Speculative
;;; Trajectory Pool & N-Gram / Tree Drafter (`std/algorithms/lineage-pool.ss`,
;;; ADR-0188 Wave-9).
;;;
;;; Replaces legacy `csrc/core/lineage_pool.c` (789L) and `kont_spec_propose_*`
;;; with 100% pure Gerbil Scheme (`0` C FFI, unboxed `s32vector` rings & hash
;;; chains, zero-alloc hot-path probing, Gerbil native mutex concurrency).
;;;
;;; Invariants preserved:
;;;   1. Strict tenant isolation: `lineage-key == 0` never reads or writes;
;;;      key `K_A` never observes trajectories appended under `K_B != K_A`.
;;;   2. Separator boundary safety (`-1` sentinel): matches & continuations
;;;      never cross trajectory separator boundaries.
;;;   3. Bounded ring memory (`max-lineages * ring-cap`, quarter-drop compaction).
;;;   4. Longest n-gram match first (`[min-ngram, 6]`), sibling pool tie-break,
;;;      strictly longer own-history match wins, leading-token deduplication.

(import :std/sync/atomic
        (only-in :clan/poo/object .def)
        (only-in :tao3k/kontinuum/std/contracts/objects AlgorithmEngineBase.)
        (only-in :tao3k/kontinuum/std/algorithms/smooth-roofline vsync-tree-width-clamp))

(export LineagePoolDrafter.
        lineage-pool?
        lineage-pool-create
        lineage-pool-clear-all!
        lineage-pool-evict!
        lineage-pool-append!
        lineage-pool-propose-ex!
        lineage-pool-propose-ngram!
        lineage-pool-propose-tree!
        lineage-pool-propose-vsync!
        lineage-pool-hits
        lineage-pool-appends
        lineage-pool-active-lineages
        lineage-pool-link-parent!
        lineage-pool-quarantine!
        lineage-pool-quarantined?
        lineage-pool-ancestors
        lineage-pool-ascent-facts
        spec-propose-ngram!
        spec-propose-tree!)

(def +lp-hash-size+    4096)
(def +lp-hash-mask+    4095)
(def +lp-sep+          -1)
(def +lp-max-w+        16)
(def +lp-max-ngram+    8)
(def +lp-hash-probes+  64)
(def +lp-own-scans+    64)

;; Strict 2-level lock DAG: `pool.mu` -> `slot.mu` (never reverse).
;; Hot propose scans release `pool.mu` after O(1) slot lookup and run fully
;; parallel across distinct lineage slots on True-SMP cores.
(defstruct lp-slot
  (mu key lru-clock len tokens prev head)
  final: #t)

(defstruct lineage-pool
  (mu max-lineages ring-cap clock-box appends-box hits-box slots key-tbl parent-tbl quarantine-tbl)
  final: #t)

(def (%lp-bigram-hash (a : :fixnum) (b : :fixnum)) => :fixnum
  (let* ((ua (bitwise-and a #xFFFFFFFF))
         (ub (bitwise-and b #xFFFFFFFF))
         (x  (bitwise-and (* ua 2654435761) #xFFFFFFFF))
         (y  (bitwise-and (* ub 2246822519) #xFFFFFFFF)))
    (fxand (fxxor x (fxarithmetic-shift-right y 7) (fxarithmetic-shift-right x 13))
           +lp-hash-mask+)))

(def (%lp-make-slot (ring-cap : :fixnum))
  (make-lp-slot
    (make-mutex 'lp-slot)
    0 0 0
    (make-s32vector ring-cap 0)
    (make-s32vector ring-cap -1)
    (make-s32vector +lp-hash-size+ -1)))

(def (%lp-slot-clear-index! (sl : lp-slot) (ring-cap : :fixnum))
  (let ((hd (lp-slot-head sl))
        (pv (lp-slot-prev sl)))
    (let lp-h ((h 0))
      (when (fx< h +lp-hash-size+)
        (s32vector-set! hd h -1)
        (lp-h (fx+ h 1))))
    (let lp-i ((i 0))
      (when (fx< i ring-cap)
        (s32vector-set! pv i -1)
        (lp-i (fx+ i 1))))))

(def (%lp-slot-index-pos! (sl : lp-slot) (pos : :fixnum))
  (let* ((toks (lp-slot-tokens sl))
         (a    (s32vector-ref toks pos))
         (b    (s32vector-ref toks (fx+ pos 1))))
    (if (or (fx= a +lp-sep+) (fx= b +lp-sep+))
      (s32vector-set! (lp-slot-prev sl) pos -1)
      (let* ((h  (%lp-bigram-hash a b))
             (hd (lp-slot-head sl)))
        (s32vector-set! (lp-slot-prev sl) pos (s32vector-ref hd h))
        (s32vector-set! hd h pos)))))

(def (%lp-slot-rebuild-index! (sl : lp-slot) (ring-cap : :fixnum))
  (%lp-slot-clear-index! sl ring-cap)
  (let ((len (lp-slot-len sl)))
    (let lp ((i 0))
      (when (fx< (fx+ i 1) len)
        (%lp-slot-index-pos! sl i)
        (lp (fx+ i 1))))))

(def (lineage-pool-create (max-lineages : :fixnum := 32) (ring-cap : :fixnum := 4096))
  (let* ((ml (if (fx<= max-lineages 0) 32 max-lineages))
         (rc (if (fx< ring-cap 32) 32 ring-cap))
         (slots (make-vector ml #f)))
    (let lp ((i 0))
      (when (fx< i ml)
        (vector-set! slots i (%lp-make-slot rc))
        (lp (fx+ i 1))))
    (make-lineage-pool (make-mutex 'lineage-pool) ml rc
                       (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                       slots (make-hash-table) (make-hash-table) (make-hash-table))))

(def (lineage-pool-clear-all! pool)
  (when (lineage-pool? pool)
    (let ((mu (lineage-pool-mu pool)))
      (mutex-lock! mu)
      (let ((ml (lineage-pool-max-lineages pool))
            (rc (lineage-pool-ring-cap pool))
            (slots (lineage-pool-slots pool)))
        (let lp ((i 0))
          (when (fx< i ml)
            (let* ((sl (vector-ref slots i))
                   (smu (lp-slot-mu sl)))
              (mutex-lock! smu)
              (lp-slot-key-set! sl 0)
              (lp-slot-lru-clock-set! sl 0)
              (lp-slot-len-set! sl 0)
              (%lp-slot-clear-index! sl rc)
              (mutex-unlock! smu))
            (lp (fx+ i 1))))
        (atomic-fxbox-set! (lineage-pool-clock-box pool) 0)
        (atomic-fxbox-set! (lineage-pool-appends-box pool) 0)
        (atomic-fxbox-set! (lineage-pool-hits-box pool) 0)
        (lineage-pool-key-tbl-set! pool (make-hash-table))
        (lineage-pool-parent-tbl-set! pool (make-hash-table))
        (lineage-pool-quarantine-tbl-set! pool (make-hash-table)))
      (mutex-unlock! mu)))
  (void))

(def (lineage-pool-evict! pool key)
  (when (and (lineage-pool? pool) (integer? key) (not (= key 0)))
    (let ((mu (lineage-pool-mu pool)))
      (mutex-lock! mu)
      (let* ((ktbl (lineage-pool-key-tbl pool))
             (sl   (hash-get ktbl key)))
        (when sl
          (hash-remove! ktbl key)
          (let ((smu (lp-slot-mu sl)))
            (mutex-lock! smu)
            (lp-slot-key-set! sl 0)
            (lp-slot-lru-clock-set! sl 0)
            (lp-slot-len-set! sl 0)
            (%lp-slot-clear-index! sl (lineage-pool-ring-cap pool))
            (mutex-unlock! smu))))
      (mutex-unlock! mu)))
  (void))

(def (%lp-find-slot-locked (pool : lineage-pool) key touch?)
  (if (or (not (integer? key)) (= key 0))
    #f
    (let ((sl (hash-get (lineage-pool-key-tbl pool) key)))
      (when (and sl touch?)
        (let ((clk (fx+ (atomic-fxbox-fetch-add! (lineage-pool-clock-box pool) 1) 1)))
          (lp-slot-lru-clock-set! sl clk)))
      sl)))

(def (%lp-get-or-alloc-slot-locked (pool : lineage-pool) key)
  (or (%lp-find-slot-locked pool key #t)
      (let ((ml (lineage-pool-max-lineages pool))
            (slots (lineage-pool-slots pool))
            (ktbl (lineage-pool-key-tbl pool)))
        (let lp ((i 0) (victim 0) (best-lru #f))
          (if (fx>= i ml)
            (let* ((sl  (vector-ref slots victim))
                   (old-k (lp-slot-key sl))
                   (clk (fx+ (atomic-fxbox-fetch-add! (lineage-pool-clock-box pool) 1) 1)))
              (when (not (= old-k 0)) (hash-remove! ktbl old-k))
              (let ((smu (lp-slot-mu sl)))
                (mutex-lock! smu)
                (lp-slot-key-set! sl key)
                (lp-slot-lru-clock-set! sl clk)
                (lp-slot-len-set! sl 0)
                (%lp-slot-clear-index! sl (lineage-pool-ring-cap pool))
                (mutex-unlock! smu))
              (hash-put! ktbl key sl)
              sl)
            (let* ((sl (vector-ref slots i))
                   (sk (lp-slot-key sl)))
              (if (= sk 0)
                (let ((clk (fx+ (atomic-fxbox-fetch-add! (lineage-pool-clock-box pool) 1) 1)))
                  (let ((smu (lp-slot-mu sl)))
                    (mutex-lock! smu)
                    (lp-slot-key-set! sl key)
                    (lp-slot-lru-clock-set! sl clk)
                    (lp-slot-len-set! sl 0)
                    (%lp-slot-clear-index! sl (lineage-pool-ring-cap pool))
                    (mutex-unlock! smu))
                  (hash-put! ktbl key sl)
                  sl)
                (let ((lc (lp-slot-lru-clock sl)))
                  (if (or (not best-lru) (< lc best-lru))
                    (lp (fx+ i 1) i lc)
                    (lp (fx+ i 1) victim best-lru))))))))))

(def (lineage-pool-append! pool key (tokens : :s32vector) (n-tokens : :fixnum) (insert-sep : :fixnum := 1)) => :fixnum
  (if (or (not (lineage-pool? pool))
          (not (integer? key))
          (= key 0)
          (fx<= n-tokens 0)
          (fx> n-tokens (s32vector-length tokens)))
    0
    (let* ((mu (lineage-pool-mu pool))
           (rc (lineage-pool-ring-cap pool))
           (sl (begin
                 (mutex-lock! mu)
                 (let ((s (%lp-get-or-alloc-slot-locked pool key)))
                   (mutex-unlock! mu)
                   s)))
           (smu (lp-slot-mu sl)))
      (mutex-lock! smu)
      (if (not (= (lp-slot-key sl) key))
        (begin (mutex-unlock! smu) 0)
        (let* ((stoks (lp-slot-tokens sl))
               (sprev (lp-slot-prev sl))
               (ins-sep? (not (fx= insert-sep 0))))
          (let ((written
                  (if (fx>= n-tokens rc)
                    (let ((off (fx- n-tokens rc)))
                      (let lp ((i 0) (w 0))
                        (if (fx>= i rc)
                          (begin
                            (lp-slot-len-set! sl w)
                            (%lp-slot-rebuild-index! sl rc)
                            w)
                          (let ((tv (s32vector-ref tokens (fx+ off i))))
                            (if (fx>= tv 0)
                              (begin
                                (s32vector-set! stoks w tv)
                                (lp (fx+ i 1) (fx+ w 1)))
                              (lp (fx+ i 1) w))))))
                    (let* ((cur-len (lp-slot-len sl))
                           (need-sep? (and ins-sep?
                                           (fx> cur-len 0)
                                           (not (fx= (s32vector-ref stoks (fx- cur-len 1)) +lp-sep+))))
                           (add-need (fx+ n-tokens (if need-sep? 1 0))))
                      (when (fx> (fx+ cur-len add-need) rc)
                        (let* ((min-drop (fx- (fx+ cur-len add-need) rc))
                               (quarter  (fxquotient rc 4))
                               (drop0    (if (and (fx< min-drop quarter) (fx<= quarter cur-len))
                                           quarter min-drop))
                               (drop     (if (fx> drop0 cur-len) cur-len drop0))
                               (keep     (fx- cur-len drop)))
                          (let lpk ((k 0))
                            (when (fx< k keep)
                              (s32vector-set! stoks k (s32vector-ref stoks (fx+ drop k)))
                              (lpk (fx+ k 1))))
                          (set! cur-len keep)
                          (lp-slot-len-set! sl cur-len)
                          (%lp-slot-rebuild-index! sl rc)
                          (set! need-sep? (and ins-sep?
                                               (fx> cur-len 0)
                                               (not (fx= (s32vector-ref stoks (fx- cur-len 1)) +lp-sep+))))))
                      (when (and need-sep? (fx< cur-len rc))
                        (s32vector-set! stoks cur-len +lp-sep+)
                        (s32vector-set! sprev cur-len -1)
                        (set! cur-len (fx+ cur-len 1))
                        (lp-slot-len-set! sl cur-len))
                      (let lpa ((i 0) (cl cur-len) (w 0))
                        (if (or (fx>= i n-tokens) (fx>= cl rc))
                          (begin
                            (lp-slot-len-set! sl cl)
                            w)
                          (let ((tid (s32vector-ref tokens i)))
                            (if (fx< tid 0)
                              (lpa (fx+ i 1) cl w)
                              (begin
                                (s32vector-set! stoks cl tid)
                                (s32vector-set! sprev cl -1)
                                (when (fx> cl 0)
                                  (%lp-slot-index-pos! sl (fx- cl 1)))
                                (lpa (fx+ i 1) (fx+ cl 1) (fx+ w 1)))))))))))
            (mutex-unlock! smu)
            (when (fx> written 0)
              (atomic-fxbox-fetch-add! (lineage-pool-appends-box pool) written))
            written))))))

;; Candidate tuple layout in a flat 4-slot candidate table (zero-alloc on reuse):
;; each slot holds `#(match-len draft-len from-pool-int toks-s32)`
(def (%lp-cand-copy-src! (dst : :s32vector) (src : :s32vector) (src-off : :fixnum) (cnt : :fixnum))
  (let lp ((k 0))
    (when (fx< k cnt)
      (s32vector-set! dst k (s32vector-ref src (fx+ src-off k)))
      (lp (fx+ k 1)))))

(def (%lp-insert-cand! cands count-box (max-b : :fixnum)
                       (mlen : :fixnum) (dlen0 : :fixnum) (from-pool : :fixnum)
                       (src : :s32vector) (src-off : :fixnum))
  (let ((dlen (if (fx> dlen0 +lp-max-w+) +lp-max-w+ dlen0)))
    (when (and (fx> dlen 0) (fx> max-b 0))
      (let ((lead (s32vector-ref src src-off))
            (cnt  (unbox count-box)))
        ;; Deduplicate by leading token (`invUniqueOracleWinner`)
        (let lp-dup ((i 0))
          (cond
           ((fx< i cnt)
            (let* ((ci (vector-ref cands i))
                   (ct (vector-ref ci 3)))
              (if (fx= (s32vector-ref ct 0) lead)
                (let ((cm (vector-ref ci 0))
                      (cd (vector-ref ci 1))
                      (cp (vector-ref ci 2)))
                  (when (or (fx> mlen cm)
                            (and (fx= mlen cm) (fx> from-pool cp))
                            (and (fx= mlen cm) (fx= from-pool cp) (fx> dlen cd)))
                    (vector-set! ci 0 mlen)
                    (vector-set! ci 1 dlen)
                    (vector-set! ci 2 from-pool)
                    (%lp-cand-copy-src! ct src src-off dlen)))
                (lp-dup (fx+ i 1)))))
           ((fx< cnt max-b)
            (let ((ci (vector-ref cands cnt)))
              (vector-set! ci 0 mlen)
              (vector-set! ci 1 dlen)
              (vector-set! ci 2 from-pool)
              (%lp-cand-copy-src! (vector-ref ci 3) src src-off dlen)
              (set-box! count-box (fx+ cnt 1))))
           (else
            ;; Replace worst candidate if strictly better
            (let lp-w ((i 1) (worst 0))
              (if (fx>= i cnt)
                (let* ((cw (vector-ref cands worst))
                       (wm (vector-ref cw 0))
                       (wp (vector-ref cw 2)))
                  (when (or (fx> mlen wm)
                            (and (fx= mlen wm) (fx> from-pool wp)))
                    (vector-set! cw 0 mlen)
                    (vector-set! cw 1 dlen)
                    (vector-set! cw 2 from-pool)
                    (%lp-cand-copy-src! (vector-ref cw 3) src src-off dlen)))
                (let* ((ci (vector-ref cands i))
                       (cw (vector-ref cands worst))
                       (im (vector-ref ci 0))
                       (ip (vector-ref ci 2))
                       (wm (vector-ref cw 0))
                       (wp (vector-ref cw 2)))
                  (if (or (fx< im wm) (and (fx= im wm) (fx< ip wp)))
                    (lp-w (fx+ i 1) i)
                    (lp-w (fx+ i 1) worst))))))))))))

(def (%lp-sort-cands! cands (cnt : :fixnum))
  (let lp-i ((i 1))
    (when (fx< i cnt)
      (let ((key (vector-ref cands i)))
        (let ((km (vector-ref key 0))
              (kp (vector-ref key 2)))
          (let lp-j ((j i))
            (if (and (fx> j 0)
                     (let* ((prev (vector-ref cands (fx- j 1)))
                            (pm (vector-ref prev 0))
                            (pp (vector-ref prev 2)))
                       (or (fx> km pm)
                           (and (fx= km pm) (fx> kp pp)))))
              (begin
                (vector-set! cands j (vector-ref cands (fx- j 1)))
                (lp-j (fx- j 1)))
              (vector-set! cands j key)))))
      (lp-i (fx+ i 1)))))

(def (%lp-make-cands-buf)
  (vector
    (vector 0 0 0 (make-s32vector +lp-max-w+ 0))
    (vector 0 0 0 (make-s32vector +lp-max-w+ 0))
    (vector 0 0 0 (make-s32vector +lp-max-w+ 0))
    (vector 0 0 0 (make-s32vector +lp-max-w+ 0))))

(def (%lp-collect-own-history! (history : :s32vector) (hist-len : :fixnum)
                               (max-w : :fixnum) (min-ngram : :fixnum)
                               (max-b : :fixnum) cands count-box
                               (scan-limit : :fixnum := +lp-own-scans+))
  (when (fx>= hist-len 4)
    (let ((max-n (if (fx> hist-len (fx+ +lp-max-ngram+ 1)) +lp-max-ngram+ (fx- hist-len 2))))
      (when (fx>= max-n min-ngram)
        (let ((last0 (s32vector-ref history (fx- hist-len 2)))
              (last1 (s32vector-ref history (fx- hist-len 1))))
          (let lp ((p (fx- hist-len 4)) (found 0))
            (when (and (fx>= p 0) (or (fx<= scan-limit 0) (fx< found scan-limit)))
              (if (and (fx= (s32vector-ref history p) last0)
                       (fx= (s32vector-ref history (fx+ p 1)) last1))
                (let* ((start (fx+ p 2))
                       (avail (fx- hist-len start)))
                  (if (fx<= avail 0)
                    (lp (fx- p 1) found)
                    (let ((mlen
                            (let lm ((m 2))
                              (if (and (fx< m max-n)
                                       (fx>= (fx- p (fx- m 1)) 0)
                                       (fx= (s32vector-ref history (fx- p (fx- m 1)))
                                            (s32vector-ref history (fx- hist-len 1 m))))
                                (lm (fx+ m 1))
                                m))))
                      (if (fx< mlen min-ngram)
                        (lp (fx- p 1) found)
                        (let ((take (if (fx< avail max-w) avail max-w)))
                          (%lp-insert-cand! cands count-box max-b mlen take 0 history start)
                          (let ((nf (fx+ found 1)))
                            (unless (and (fx= max-b 1) (fx= mlen max-n) (fx= take max-w))
                              (lp (fx- p 1) nf))))))))
                (lp (fx- p 1) found)))))))))

(def (%lp-propose-tree-core! pool key (history : :s32vector) (hist-len : :fixnum)
                             (max-w0 : :fixnum) (min-ngram0 : :fixnum) (max-b0 : :fixnum)
                             (out-branch-tokens : :s32vector) (out-off : :fixnum) out-branch-lens
                             out-meta2 out-from-pool) => :fixnum
  (when (and (s32vector? out-meta2) (fx>= (s32vector-length out-meta2) 2))
    (s32vector-set! out-meta2 0 0)
    (s32vector-set! out-meta2 1 0))
  (when (and (u32vector? out-meta2) (fx>= (u32vector-length out-meta2) 2))
    (u32vector-set! out-meta2 0 0)
    (u32vector-set! out-meta2 1 0))
  (when (and (s32vector? out-from-pool) (fx>= (s32vector-length out-from-pool) 1))
    (s32vector-set! out-from-pool 0 0))
  (if (or (fx<= max-w0 0) (fx<= max-b0 0) (fx< hist-len 2) (fx< out-off 0)
          (fx> hist-len (s32vector-length history)))
    0
    (let* ((max-b (if (fx> max-b0 4) 4 max-b0))
           (max-w (if (fx> max-w0 +lp-max-w+) +lp-max-w+ max-w0))
           (min-n (if (fx< min-ngram0 2) 2 min-ngram0))
           (max-n (if (fx>= hist-len +lp-max-ngram+) +lp-max-ngram+ hist-len))
           (cands (%lp-make-cands-buf))
           (count-box (box 0)))
      ;; 1. Probe lineage pool if provided, key != 0, and key/ancestors not quarantined.
      ;;    Sharded concurrency: `pool.mu` is held ONLY for O(1) slot lookup;
      ;;    bigram chain probing runs strictly under per-slot `lp-slot-mu`.
      (when (and (lineage-pool? pool) (integer? key) (not (= key 0)) (fx>= max-n min-n))
        (let* ((mu (lineage-pool-mu pool))
               (rc (lineage-pool-ring-cap pool))
               (last0 (s32vector-ref history (fx- hist-len 2)))
               (last1 (s32vector-ref history (fx- hist-len 1)))
               (h (%lp-bigram-hash last0 last1))
               (tmp (make-s32vector +lp-max-w+ 0))
               (probe-pairs
                 (begin
                   (mutex-lock! mu)
                   (let ((res
                           (if (%lp-chain-quarantined-locked? pool key)
                             '()
                             (let ((ktbl (lineage-pool-key-tbl pool)))
                               (let lp-k ((ks (cons key (%lp-ancestors-locked pool key 8)))
                                          (acc '()))
                                 (if (null? ks)
                                   (reverse acc)
                                   (let* ((pk (car ks))
                                          (sl (hash-get ktbl pk)))
                                     (lp-k (cdr ks)
                                           (if sl (cons (cons pk sl) acc) acc)))))))))
                     (mutex-unlock! mu)
                     res))))
          (for-each
            (lambda (pair)
              (let* ((pk  (car pair))
                     (sl  (cdr pair))
                     (smu (lp-slot-mu sl)))
                (mutex-lock! smu)
                (when (and (= (lp-slot-key sl) pk) (fx>= (lp-slot-len sl) 3))
                  (let ((sl-len (lp-slot-len sl))
                        (stoks  (lp-slot-tokens sl))
                        (sprev  (lp-slot-prev sl))
                        (shead  (lp-slot-head sl)))
                    (let lp-p ((cur (s32vector-ref shead h)) (probes 0))
                      (when (and (fx>= cur 0) (fx< cur rc) (fx< probes +lp-hash-probes+))
                        (let ((nxt (s32vector-ref sprev cur))
                              (p   cur))
                          (if (or (fx>= (fx+ p 2) sl-len)
                                  (not (fx= (s32vector-ref stoks p) last0))
                                  (not (fx= (s32vector-ref stoks (fx+ p 1)) last1))
                                  (fx= (s32vector-ref stoks (fx+ p 2)) +lp-sep+))
                            (lp-p nxt (fx+ probes 1))
                            (let ((mlen
                                    (let lm ((m 2))
                                      (if (and (fx< m max-n)
                                               (fx>= p (fx- m 1)))
                                        (let ((tk (s32vector-ref stoks (fx- p (fx- m 1)))))
                                          (if (or (fx= tk +lp-sep+)
                                                  (not (fx= tk (s32vector-ref history (fx- hist-len 1 m)))))
                                            m
                                            (lm (fx+ m 1))))
                                        m))))
                              (if (fx< mlen min-n)
                                (lp-p nxt (fx+ probes 1))
                                (let* ((start (fx+ p 2))
                                       (take
                                         (let lt ((k 0))
                                           (if (and (fx< k max-w) (fx< (fx+ start k) sl-len))
                                             (let ((tk (s32vector-ref stoks (fx+ start k))))
                                               (if (fx= tk +lp-sep+)
                                                 k
                                                 (begin
                                                   (s32vector-set! tmp k tk)
                                                   (lt (fx+ k 1)))))
                                             k))))
                                  (when (fx> take 0)
                                    (%lp-insert-cand! cands count-box max-b mlen take 1 tmp 0))
                                  (unless (and (fx= max-b 1) (fx= mlen max-n) (fx= take max-w))
                                    (lp-p nxt (fx+ probes 1))))))))))
                    (let ((clk (atomic-fxbox-ref (lineage-pool-clock-box pool))))
                      (when (> clk (lp-slot-lru-clock sl))
                        (lp-slot-lru-clock-set! sl clk)))))
                (mutex-unlock! smu)))
            probe-pairs)))

      ;; 2. Merge own history candidates (strictly longer own match beats pool!)
      (%lp-collect-own-history! history hist-len max-w min-n max-b cands count-box
                                (if (lineage-pool? pool) +lp-own-scans+ 0))
      (let ((cnt (unbox count-box)))
        (if (fx= cnt 0)
          0
          (begin
            (%lp-sort-cands! cands cnt)
            (let* ((top (vector-ref cands 0))
                   (top-mlen (vector-ref top 0))
                   (top-from (vector-ref top 2)))
              (let lp-o ((i 0))
                (when (fx< i cnt)
                  (let* ((ci (vector-ref cands i))
                         (dl (vector-ref ci 1))
                         (ct (vector-ref ci 3))
                         (base (fx+ out-off (fx* i max-w))))
                    (when (u32vector? out-branch-lens)
                      (u32vector-set! out-branch-lens i dl))
                    (let lp-k ((k 0))
                      (when (fx< k dl)
                        (s32vector-set! out-branch-tokens (fx+ base k) (s32vector-ref ct k))
                        (lp-k (fx+ k 1)))))
                  (lp-o (fx+ i 1))))
              (when (and (s32vector? out-meta2) (fx>= (s32vector-length out-meta2) 2))
                (s32vector-set! out-meta2 0 top-mlen)
                (s32vector-set! out-meta2 1 top-from))
              (when (and (u32vector? out-meta2) (fx>= (u32vector-length out-meta2) 2))
                (u32vector-set! out-meta2 0 top-mlen)
                (u32vector-set! out-meta2 1 top-from))
              (when (and (s32vector? out-from-pool) (fx>= (s32vector-length out-from-pool) 1))
                (s32vector-set! out-from-pool 0 top-from))
              (when (and (fx> top-from 0) (lineage-pool? pool))
                (atomic-fxbox-fetch-add! (lineage-pool-hits-box pool) 1))
              cnt)))))))

(def (lineage-pool-propose-tree! pool key (history : :s32vector) (hist-len : :fixnum)
                                 (max-w : :fixnum) (min-ngram : :fixnum) (max-branches : :fixnum)
                                 (out-branch-tokens : :s32vector) (out-branch-lens : :u32vector)
                                 (out-from-pool #f)) => :fixnum
  (%lp-propose-tree-core! pool key history hist-len max-w min-ngram max-branches
                          out-branch-tokens 0 out-branch-lens #f out-from-pool))

(def (lineage-pool-propose-ex! pool key (history : :s32vector) (hist-len : :fixnum)
                               (max-w : :fixnum) (min-ngram : :fixnum)
                               (out-drafts : :s32vector) (out-off : :fixnum) out-meta2) => :fixnum
  (let* ((blens (make-u32vector 1 0))
         (nb (%lp-propose-tree-core! pool key history hist-len max-w min-ngram 1
                                     out-drafts out-off blens out-meta2 #f)))
    (if (fx> nb 0) (u32vector-ref blens 0) 0)))

(def (lineage-pool-propose-ngram! pool key (history : :s32vector) (hist-len : :fixnum)
                                  (max-w : :fixnum) (min-ngram : :fixnum)
                                  (out-drafts : :s32vector) (out-from-pool #f)) => :fixnum
  (let* ((blens (make-u32vector 1 0))
         (nb (%lp-propose-tree-core! pool key history hist-len max-w min-ngram 1
                                     out-drafts 0 blens #f out-from-pool)))
    (if (fx> nb 0) (u32vector-ref blens 0) 0)))

;; Post-Bandwidth 4-Tier Forced-First & 120Hz VSync-Bounded Draft Gate:
;;   - Tier 0 (`forced-singleton?`): `|O(C)| == 1`, zero drafting, zero DRAM (`0`).
;;   - Quarantined / Unsat-Core causal cone: fail-closed `0` dead reads.
;;   - Tier 1 (Zero-DRAM sharded lineage draft): clamps `W <= 16` (`<= 1500 us` VSync).
(def (lineage-pool-propose-vsync! pool key (history : :s32vector) (hist-len : :fixnum)
                                  (req-w : :fixnum) (min-ngram : :fixnum)
                                  (per-tok-us : :fixnum) (forced-singleton? : :boolean)
                                  (out-drafts : :s32vector))
  (cond
   (forced-singleton?
    (values 'tier0-forced-zero-dram 0))
   ((and (lineage-pool? pool) (lineage-pool-quarantined? pool key))
    (values 'quarantined-dead-cone 0))
   (else
    (let* ((eff-w (fxmin (fxmin req-w +lp-max-w+)
                         (vsync-tree-width-clamp req-w (fxmax 1 per-tok-us))))
           (n (lineage-pool-propose-ngram! pool key history hist-len eff-w min-ngram out-drafts #f)))
      (values (if (fx> n 0) 'tier1-lineage-draft 'tier1-miss) n)))))

(def (lineage-pool-hits pool)
  (if (not (lineage-pool? pool))
    0
    (atomic-fxbox-ref (lineage-pool-hits-box pool))))

(def (lineage-pool-appends pool)
  (if (not (lineage-pool? pool))
    0
    (atomic-fxbox-ref (lineage-pool-appends-box pool))))

(def (lineage-pool-active-lineages pool) => :fixnum
  (if (not (lineage-pool? pool))
    0
    (let ((mu (lineage-pool-mu pool)))
      (mutex-lock! mu)
      (let ((ml (lineage-pool-max-lineages pool))
            (slots (lineage-pool-slots pool)))
        (let lp ((i 0 :- :fixnum) (acc 0 :- :fixnum))
          => :fixnum
          (if (fx>= i ml)
            (begin (mutex-unlock! mu) acc)
            (let ((sl (vector-ref slots i)))
              (lp (fx+ i 1)
                  (if (and (not (= (lp-slot-key sl) 0)) (fx> (lp-slot-len sl) 0))
                    (fx+ acc 1)
                    acc)))))))))

(def (spec-propose-ngram! (history : :s32vector) (hist-len : :fixnum)
                          (max-w : :fixnum) (min-ngram : :fixnum)
                          (out-drafts : :s32vector)) => :fixnum
  (let* ((blens (make-u32vector 1 0))
         (nb (%lp-propose-tree-core! #f 0 history hist-len max-w min-ngram 1
                                     out-drafts 0 blens #f #f)))
    (if (fx> nb 0) (u32vector-ref blens 0) 0)))

(def (spec-propose-tree! (history : :s32vector) (hist-len : :fixnum)
                         (max-w : :fixnum) (min-ngram : :fixnum) (max-branches : :fixnum)
                         (out-branch-tokens : :s32vector) (out-branch-lens : :u32vector)) => :fixnum
  (%lp-propose-tree-core! #f 0 history hist-len max-w min-ngram max-branches
                          out-branch-tokens 0 out-branch-lens #f #f))

;; --- Ascent Datalog Lineage-Graph Relation Hooks (ADR-0188 Wave-9) ---
;; Bridges speculative lineage trajectories directly into Gerbil-Ascent
;; (`parent_edge`, `ancestor`, transitive `invalidated`/quarantine) with
;; cycle rejection and zero overhead on unlinked flat keys.

(def (%lp-ancestors-locked (pool : lineage-pool) key (max-depth : :fixnum))
  (let ((ptbl (lineage-pool-parent-tbl pool)))
    (if (fx= (hash-length ptbl) 0)
      '()
      (let lp ((cur key) (d 0) (seen (list key)) (acc '()))
        (if (fx>= d max-depth)
          (reverse acc)
          (let ((p (hash-get ptbl cur)))
            (if (or (not p) (= p 0) (member p seen))
              (reverse acc)
              (lp p (fx+ d 1) (cons p seen) (cons p acc)))))))))

(def (%lp-chain-quarantined-locked? (pool : lineage-pool) key) => :boolean
  (let ((qtbl (lineage-pool-quarantine-tbl pool)))
    (if (fx= (hash-length qtbl) 0)
      #f
      (if (hash-get qtbl key)
        #t
        (let lp ((ancs (%lp-ancestors-locked pool key 16)))
          => :boolean
          (cond
           ((null? ancs) #f)
           ((hash-get qtbl (car ancs)) #t)
           (else (lp (cdr ancs)))))))))

(def (lineage-pool-link-parent! pool child-key parent-key) => :boolean
  (if (or (not (lineage-pool? pool))
          (not (integer? child-key)) (not (integer? parent-key))
          (= child-key 0) (= parent-key 0) (= child-key parent-key))
    #f
    (let ((mu (lineage-pool-mu pool)))
      (mutex-lock! mu)
      ;; Fail-closed cycle prevention: reject if child is already an ancestor of parent
      (let ((cycle? (and (member child-key (%lp-ancestors-locked pool parent-key 16)) #t)))
        (unless cycle?
          (hash-put! (lineage-pool-parent-tbl pool) child-key parent-key))
        (mutex-unlock! mu)
        (not cycle?)))))

(def (lineage-pool-quarantine! pool key) => :void
  (when (and (lineage-pool? pool) (integer? key) (not (= key 0)))
    (let ((mu (lineage-pool-mu pool)))
      (mutex-lock! mu)
      (hash-put! (lineage-pool-quarantine-tbl pool) key #t)
      (mutex-unlock! mu)))
  (void))

(def (lineage-pool-quarantined? pool key) => :boolean
  (if (or (not (lineage-pool? pool)) (not (integer? key)) (= key 0))
    #f
    (let ((mu (lineage-pool-mu pool)))
      (mutex-lock! mu)
      (let ((q (%lp-chain-quarantined-locked? pool key)))
        (mutex-unlock! mu)
        q))))

(def (lineage-pool-ancestors pool key (max-depth : :fixnum := 16))
  (if (or (not (lineage-pool? pool)) (not (integer? key)) (= key 0))
    '()
    (let ((mu (lineage-pool-mu pool)))
      (mutex-lock! mu)
      (let ((res (%lp-ancestors-locked pool key max-depth)))
        (mutex-unlock! mu)
        res))))

;; Export structured Ascent EDB facts:
;;   `((parent_edge (child parent) ...) (lineage_slot (key len active?) ...) (invalidated (key) ...))`
(def (lineage-pool-ascent-facts pool)
  (if (not (lineage-pool? pool))
    '((parent_edge) (lineage_slot) (invalidated))
    (let ((mu (lineage-pool-mu pool)))
      (mutex-lock! mu)
      (let ((edges '())
            (slots-facts '())
            (invals '())
            (ml (lineage-pool-max-lineages pool))
            (slots (lineage-pool-slots pool)))
        (hash-for-each
          (lambda (c p) (set! edges (cons (list c p) edges)))
          (lineage-pool-parent-tbl pool))
        (hash-for-each
          (lambda (k _v) (set! invals (cons (list k) invals)))
          (lineage-pool-quarantine-tbl pool))
        (let lp ((i 0))
          (when (fx< i ml)
            (let* ((sl (vector-ref slots i))
                   (sk (lp-slot-key sl))
                   (ln (lp-slot-len sl)))
              (when (not (= sk 0))
                (set! slots-facts (cons (list sk ln (fx> ln 0)) slots-facts))))
            (lp (fx+ i 1))))
        (mutex-unlock! mu)
        (list (cons 'parent_edge (reverse edges))
              (cons 'lineage_slot (reverse slots-facts))
              (cons 'invalidated (reverse invals)))))))

(def %lp-create        lineage-pool-create)
(def %lp-clear-all!    lineage-pool-clear-all!)
(def %lp-evict!        lineage-pool-evict!)
(def %lp-append!       lineage-pool-append!)
(def %lp-propose-ex!   lineage-pool-propose-ex!)
(def %lp-propose-ng!   lineage-pool-propose-ngram!)
(def %lp-propose-tr!   lineage-pool-propose-tree!)
(def %lp-propose-vsync! lineage-pool-propose-vsync!)
(def %lp-spec-ng!      spec-propose-ngram!)
(def %lp-spec-tr!      spec-propose-tree!)
(def %lp-hits          lineage-pool-hits)
(def %lp-appends       lineage-pool-appends)
(def %lp-active        lineage-pool-active-lineages)
(def %lp-link-parent!  lineage-pool-link-parent!)
(def %lp-quarantine!   lineage-pool-quarantine!)
(def %lp-quarantined?  lineage-pool-quarantined?)
(def %lp-ancestors     lineage-pool-ancestors)
(def %lp-ascent-facts  lineage-pool-ascent-facts)

(.def (LineagePoolDrafter. self [AlgorithmEngineBase.])
  feature-name: 'lineage-pool
  implementation-name: 'zero-ffi-ascent-calibrated-lineage-pool-drafter
  zero-ulp-exact?: #t
  zero-ffi?: #t
  create:             (lambda (max-lineages ring-cap) (%lp-create max-lineages ring-cap))
  clear-all!:         (lambda (pool) (%lp-clear-all! pool))
  evict!:             (lambda (pool key) (%lp-evict! pool key))
  append!:            (lambda (pool key toks n sep) (%lp-append! pool key toks n sep))
  propose-ex!:        (lambda (pool key hist hlen mw mn out off meta2)
                        (%lp-propose-ex! pool key hist hlen mw mn out off meta2))
  propose-ngram!:     (lambda (pool key hist hlen mw mn out . opt)
                        (%lp-propose-ng! pool key hist hlen mw mn out (if (pair? opt) (car opt) #f)))
  propose-tree!:      (lambda (pool key hist hlen mw mn mb ot ol . opt)
                        (%lp-propose-tr! pool key hist hlen mw mn mb ot ol (if (pair? opt) (car opt) #f)))
  propose-vsync!:     (lambda (pool key hist hlen rw mn pt-us forced? out)
                        (%lp-propose-vsync! pool key hist hlen rw mn pt-us forced? out))
  spec-propose-ngram!: (lambda (hist hlen mw mn out) (%lp-spec-ng! hist hlen mw mn out))
  spec-propose-tree!:  (lambda (hist hlen mw mn mb ot ol) (%lp-spec-tr! hist hlen mw mn mb ot ol))
  hits:               (lambda (pool) (%lp-hits pool))
  appends:            (lambda (pool) (%lp-appends pool))
  active-lineages:    (lambda (pool) (%lp-active pool))
  link-parent!:       (lambda (pool child parent) (%lp-link-parent! pool child parent))
  quarantine!:        (lambda (pool key) (%lp-quarantine! pool key))
  quarantined?:       (lambda (pool key) (%lp-quarantined? pool key))
  ancestors:          (lambda (pool key) (%lp-ancestors pool key))
  ascent-facts:       (lambda (pool) (%lp-ascent-facts pool)))
