// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
// Benchmark adapter. The caller supplies the render rectangle and the requested
// subrectangle in full-page coordinates. Return packed RGB in caller storage.
#include <poppler/cpp/poppler-document.h>
#include <poppler/cpp/poppler-page.h>
#include <poppler/cpp/poppler-page-renderer.h>

#include <cstddef>
#include <cstring>
#include <memory>

extern "C" poppler::document* open_edition(const char* file) {
    return poppler::document::load_from_file(file);
}

extern "C" void close_edition(poppler::document* edition) {
    delete edition;
}

extern "C" bool render_view(poppler::document* edition, int page,
                            int x, int y, int w, int h,
                            int left, int top, int width, int height,
                            char* rgb, size_t capacity, bool font_hinting) {
    if (!edition || page < 0 || page >= edition->pages() ||
        x < 0 || y < 0 || left < x || top < y ||
        width <= 0 || height <= 0 || w < width || h < height ||
        left - x > w - width || top - y > h - height ||
        !rgb || capacity / 3 / width < static_cast<size_t>(height)) {
        return false;
    }
    std::unique_ptr<poppler::page> source(edition->create_page(page));
    if (!source) return false;
    poppler::page_renderer renderer;
    renderer.set_image_format(poppler::image::format_rgb24);
    renderer.set_paper_color(0xffffffff);
    renderer.set_render_hints(poppler::page_renderer::antialiasing |
                              poppler::page_renderer::text_antialiasing |
                              (font_hinting ? poppler::page_renderer::text_hinting : 0));
    auto image = renderer.render_page(source.get(), 72, 72, x, y, w, h);
    if (!image.is_valid() || image.width() != w || image.height() != h) return false;
    for (int row = 0; row < height; ++row) {
        const char* pixels = image.const_data() + size_t(top - y + row) * image.bytes_per_row();
        std::memcpy(rgb + size_t(row) * width * 3, pixels + size_t(left - x) * 3, size_t(width) * 3);
    }
    return true;
}
