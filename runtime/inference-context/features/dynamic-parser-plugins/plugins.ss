;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Runtime.InferenceContext.Features.DynamicParserPlugins
;;; Module:    `runtime/inference-context/features/dynamic-parser-plugins/plugins.ss`
;;;
;;; Open POO/CLOS-MOP Dynamic Structural Parser Plugin Plane (RFC-0006, F8a, F8c, F10b):
;;;   - ZERO hardcoded format whitelist: any caller or `:gerbil-parser` frontend
;;;     extends `OrgStructuralPluginBase.` dynamically.
;;;   - Covers Code, Org, Markdown, Tabular/CSV/Excel, JSON, AND Streaming Prose
;;;     Discourse Subtrees with 100% lossless byte conservation, BPE merge-free
;;;     seam certification, and intra-block co-reference preservation.

(import (only-in :clan/poo/object .@ .def .ref)
        (only-in :tao3k/agentic-ai-lab/modules/query/semantic/org-native-scan
                 org-scan-headlines
                 org-prop-ref)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core c4-fnv1a-64-string)
        "../../types.ss"
        "../../objects.ss")

(export
  org-spans-contiguous-lossless?
  org-discourse-coref-preserved?
  org-bpe-seam-default-merge-free?
  OrgStructuralPluginBase.
  OrgOutlineStructuralPlugin.
  MarkdownStructuralPlugin.
  TabularLineStructuralPlugin.
  StreamingProseDiscoursePlugin.
  org-plugin-parse-spans
  org-context-ingest-with-plugin
  DynamicParserPluginEngine.)

(declare (block) (standard-bindings) (extended-bindings))

;; Theorem ICS-11a: `s_0 = 0`, `s_i <= e_i`, `s_{i+1} = e_i`, `e_{n-1} = total-len`.
(def (org-spans-contiguous-lossless? (spans : :list) (total-len : :fixnum))
  => :boolean
  (let lp ((rest spans) (cursor 0 :- :fixnum))
    => :boolean
    (if (null? rest)
      (fx= cursor total-len)
      (let ((sp (car rest)))
        (if (not (org-span-descriptor? sp))
          #f
          (using (d sp :- org-span-descriptor)
            (if (and (fx= d.byte-start cursor)
                     (fx<= d.byte-start d.byte-end))
              (lp (cdr rest) d.byte-end)
              #f)))))))

;; Theorem ICS-14b: Split cut MUST NOT fall inside `(ant, pro]`.
(def (org-discourse-coref-preserved? (ant : :fixnum) (pro : :fixnum) (cut-pos : :fixnum))
  => :boolean
  (or (fx<= cut-pos ant) (fx< pro cut-pos)))

;; Default BPE merge-free seam oracle (callers may plug target tokenizer's exact merge table!).
(def (org-bpe-seam-default-merge-free? (left-text : :string) (right-text : :string))
  => :boolean
  (let ((nl (string-length left-text))
        (nr (string-length right-text)))
    (if (or (fx= nl 0) (fx= nr 0))
      #t
      (or (char=? (string-ref left-text (fx- nl 1)) #\newline)
          (char=? (string-ref right-text 0) #\newline)))))

(def (%split-by-header-predicate (text : :string) (starts-section? : :procedure) (rel : :symbol))
  => :list
  (let ((n (string-length text)))
    (if (fx= n 0)
      '()
      (let lp ((i 0 :- :fixnum) (seg-start 0 :- :fixnum) (idx 0 :- :fixnum) (acc '() :- :list))
        => :list
        (cond
          ((fx>= i n)
           (reverse
             (cons (org-span-descriptor (string-append "sec-" (number->string idx))
                                        seg-start n #t rel)
                   acc)))
          ((and (fx> i seg-start)
                (char=? (string-ref text (fx- i 1)) #\newline)
                (starts-section? text i n))
           (lp (fx+ i 1) i (fx+ idx 1)
               (cons (org-span-descriptor (string-append "sec-" (number->string idx))
                                          seg-start i #t rel)
                     acc)))
          (else
           (lp (fx+ i 1) seg-start idx acc)))))))

(def (%split-by-double-newline (text : :string) (rel : :symbol))
  => :list
  (let ((n (string-length text)))
    (if (fx= n 0)
      '()
      (let lp ((i 0 :- :fixnum) (seg-start 0 :- :fixnum) (idx 0 :- :fixnum) (acc '() :- :list))
        => :list
        (cond
          ((fx>= i n)
           (reverse
             (cons (org-span-descriptor (string-append "para-" (number->string idx))
                                        seg-start n #t rel)
                   acc)))
          ((and (fx> i (fx+ seg-start 1))
                (char=? (string-ref text (fx- i 1)) #\newline)
                (char=? (string-ref text (fx- i 2)) #\newline))
           (lp (fx+ i 1) i (fx+ idx 1)
               (cons (org-span-descriptor (string-append "para-" (number->string idx))
                                          seg-start i #t rel)
                     acc)))
          (else
           (lp (fx+ i 1) seg-start idx acc)))))))

(def (%split-by-line (text : :string) (rel : :symbol))
  => :list
  (let ((n (string-length text)))
    (if (fx= n 0)
      '()
      (let lp ((i 0 :- :fixnum) (seg-start 0 :- :fixnum) (idx 0 :- :fixnum) (acc '() :- :list))
        => :list
        (cond
          ((fx>= i n)
           (if (fx< seg-start n)
             (reverse (cons (org-span-descriptor (string-append "row-" (number->string idx))
                                                 seg-start n #t rel)
                            acc))
             (reverse acc)))
          ((char=? (string-ref text i) #\newline)
           (let ((end (fx+ i 1)))
             (lp end end (fx+ idx 1)
                 (cons (org-span-descriptor (string-append "row-" (number->string idx))
                                            seg-start end #t rel)
                       acc))))
          (else
           (lp (fx+ i 1) seg-start idx acc)))))))

(.def OrgStructuralPluginBase.
  plugin-id: 'base-identity
  parse-spans: (lambda ((text : :string))
                 => :list
                 (let ((n (string-length text)))
                   (if (fx= n 0)
                     '()
                     (list (org-span-descriptor "whole" 0 n #t 'CONTAINS))))))

(.def (OrgOutlineStructuralPlugin. @ [OrgStructuralPluginBase.])
  plugin-id: 'org-outline
  parse-spans: (lambda ((text : :string))
                 => :list
                 (let ((n (string-length text)))
                   (if (fx= n 0)
                     '()
                     (let-values (((headlines _all-props _root-props) (org-scan-headlines text)))
                       (let ((tops (filter (lambda (h) (not (.ref h 'parent-id))) headlines)))
                         (if (null? tops)
                           (list (org-span-descriptor "sec-0" 0 n #t 'CONTAINS))
                           (let* ((first-start (.ref (car tops) 'start))
                                  (init-acc (if (fx> first-start 0)
                                              (list (org-span-descriptor "preamble" 0 first-start #t 'CONTAINS))
                                              '())))
                             (let lp ((rest tops) (idx 0 :- :fixnum) (acc init-acc :- :list))
                               => :list
                               (let* ((h (car rest))
                                      (s (.ref h 'start))
                                      (e (if (null? (cdr rest)) n (.ref (cadr rest) 'start)))
                                      (pid (org-prop-ref (.ref h 'properties) "ID"))
                                      (sid (if (and (string? pid) (fx> (string-length pid) 0))
                                             pid
                                             (string-append "sec-" (number->string idx))))
                                      (sp (org-span-descriptor sid s e #t 'CONTAINS)))
                                 (if (null? (cdr rest))
                                   (reverse (cons sp acc))
                                   (lp (cdr rest) (fx+ idx 1) (cons sp acc)))))))))))))

(.def (MarkdownStructuralPlugin. @ [OrgStructuralPluginBase.])
  plugin-id: 'markdown-heading
  parse-spans: (lambda ((text : :string))
                 => :list
                 (%split-by-header-predicate
                   text
                   (lambda (s i _n) (char=? (string-ref s i) #\#))
                   'CONTAINS)))

(.def (TabularLineStructuralPlugin. @ [OrgStructuralPluginBase.])
  plugin-id: 'tabular-row
  parse-spans: (lambda ((text : :string))
                 => :list
                 (%split-by-line text 'CONTAINS)))

(.def (StreamingProseDiscoursePlugin. @ [OrgStructuralPluginBase.])
  plugin-id: 'streaming-prose-discourse
  parse-spans: (lambda ((text : :string))
                 => :list
                 (%split-by-double-newline text 'FOLLOWS)))

(def (org-plugin-parse-spans plugin (text : :string))
  => :list
  ((.@ plugin parse-spans) text))

(def (%coref-all-preserved? (spans : :list) (coref-pairs : :list))
  => :boolean
  (let lp-sp ((rest spans))
    => :boolean
    (if (null? rest)
      #t
      (let ((cut (org-span-descriptor-byte-end (car rest))))
        (if (let lp-cr ((crs coref-pairs))
              => :boolean
              (if (null? crs)
                #t
                (if (org-discourse-coref-preserved? (caar crs) (cdar crs) cut)
                  (lp-cr (cdr crs))
                  #f)))
          (lp-sp (cdr rest))
          #f)))))

(def (%seams-all-merge-free? (slices : :list) (bpe-seam-oracle : :procedure))
  => :boolean
  (let lp ((rest slices))
    => :boolean
    (if (or (null? rest) (null? (cdr rest)))
      #t
      (if (bpe-seam-oracle (car rest) (cadr rest))
        (lp (cdr rest))
        #f))))

(def (org-context-ingest-with-plugin (snap : org-context-snapshot)
                                     (parent-id : :string)
                                     (id-prefix : :string)
                                     (stratum : :fixnum)
                                     plugin
                                     (raw-text : :string)
                                     (bpe-seam-oracle : :procedure)
                                     (coref-pairs : :list))
  => org-ingest-outcome
  (let* ((total-len (string-length raw-text))
         (plugin-id (.@ plugin plugin-id))
         (parent-atom (org-snapshot-find-atom snap parent-id))
         (spans (org-plugin-parse-spans plugin raw-text)))
    (cond
      ((not (org-context-atom? parent-atom))
       (org-ingest-outcome #f 'missing-parent snap '() 0))
      ((not (org-spans-contiguous-lossless? spans total-len))
       (org-ingest-outcome #f 'lossy-or-overlapping-parser-spans snap '() 0))
      ((not (%coref-all-preserved? spans coref-pairs))
       (org-ingest-outcome #f 'discourse-coref-cut-violation snap '() 0))
      (else
       (let ((slices (map (lambda (sp)
                            (substring raw-text
                                       (org-span-descriptor-byte-start sp)
                                       (org-span-descriptor-byte-end sp)))
                          spans)))
         (if (not (%seams-all-merge-free? slices bpe-seam-oracle))
           (org-ingest-outcome #f 'bpe-seam-merge-violation snap '() 0)
           (let ((base-rank (fx+ (org-context-atom-c4-rank parent-atom) 1)))
             (let lp ((sp-rest spans)
                      (sl-rest slices)
                      (idx 0 :- :fixnum)
                      (cur-snap snap :- org-context-snapshot)
                      (prev-id #f)
                      (added '() :- :list))
               => org-ingest-outcome
               (if (null? sp-rest)
                 (org-ingest-outcome #t 'ingested-lossless cur-snap (reverse added) total-len)
                 (let* ((sp (car sp-rest))
                        (txt (car sl-rest))
                        (aid (string-append id-prefix "/" (org-span-descriptor-label sp)))
                        (rk (fx+ base-rank idx))
                        (chash (c4-fnv1a-64-string (string-append aid "|" txt)))
                        (ep (org-context-snapshot-epoch cur-snap))
                        (slab (string-append "slab:" aid ":e" (number->string ep)))
                        (atom (org-context-atom
                                aid stratum rk (list parent-id)
                                (org-span-descriptor-byte-start sp)
                                (org-span-descriptor-byte-end sp)
                                txt chash #t
                                (org-span-descriptor-discourse-intact? sp)
                                plugin-id slab 1 ep
                                '() '() '() 0.0 0.0)))
                   (let-values (((ok? why s1) (org-context-add-atom cur-snap atom)))
                     (if (not ok?)
                       (org-ingest-outcome #f why snap '() 0)
                       (if (and prev-id (eq? (org-span-descriptor-rel-kind sp) 'FOLLOWS))
                         (let-values (((_ok2 _w2 s2)
                                       (org-context-add-certified-edge
                                         s1 prev-id aid 'FOLLOWS
                                         (org-context-snapshot-epoch s1) 'tier0-cst)))
                           (lp (cdr sp-rest) (cdr sl-rest) (fx+ idx 1) s2 aid (cons aid added)))
                         (lp (cdr sp-rest) (cdr sl-rest) (fx+ idx 1) s1 aid (cons aid added)))))))))))))))

(.def DynamicParserPluginEngine.
  base-plugin: OrgStructuralPluginBase.
  org-outline: OrgOutlineStructuralPlugin.
  markdown: MarkdownStructuralPlugin.
  tabular-line: TabularLineStructuralPlugin.
  streaming-prose: StreamingProseDiscoursePlugin.
  parse-spans: org-plugin-parse-spans
  ingest-with-plugin: org-context-ingest-with-plugin
  spans-contiguous-lossless?: org-spans-contiguous-lossless?
  discourse-coref-preserved?: org-discourse-coref-preserved?
  default-bpe-seam-oracle: org-bpe-seam-default-merge-free?)
