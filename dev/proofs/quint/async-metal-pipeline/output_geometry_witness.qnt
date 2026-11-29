// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module output_geometry_witness {
  import structured_batch as B from "./structured_batch"
  import structured_fixture as F from "./structured_fixture"
  import structured_row as R from "./structured_row"
  import output_domain as D from "./output_domain"

  // Optional descriptor from the pinned Qwen2.5-7B output head and tokenizer.
  // Only this witness depends on their geometry. Scores and device events are symbolic.
  pure val wide = { ...F::regular, domain: {rows: 152064, mapped: Set((0,151664)), controls: 151643.to(151664)} }
  run wideDescriptorTest = {
    val start = B::initialize(wide,F::baseline(wide))
    val masking = B::startMask(B::encodeReturn(B::encodeStart(start,B::a),B::a),B::a)
    val k = B::binding(masking.rows.get(B::a),B::a)
    assert(and {
      B::modelSubstitution(wide,0,151642),
      D::words(wide.domain) == 2376,
      D::wordsPerShard(wide.domain,4) == 594, D::wordsPerShard(wide.domain,3) == 792,
      B::storeShard(masking,B::a,k,3,Set(151642)) != masking,
      B::storeShard(masking,B::a,k,3,Set(151645)) == masking,
      B::storeShard(masking,B::a,k,3,Set(152063)) == masking,
      not(R::eligible({key:k,words:2376,allowed:Set(1,152063)},k)),
    })
  }
}
