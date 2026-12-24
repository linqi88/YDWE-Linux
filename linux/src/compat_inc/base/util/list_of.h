#pragma once
#include <map>
#include <vector>
#include <utility>

namespace base {
    template <typename K, typename V>
    struct map_list_builder {
        std::vector<std::pair<K, V>> items;
        map_list_builder(K k, V v) { items.emplace_back(std::move(k), std::move(v)); }
        map_list_builder& operator()(K k, V v) { items.emplace_back(std::move(k), std::move(v)); return *this; }
        template <typename MapT>
        operator MapT() const { return MapT(items.begin(), items.end()); }
    };
    template <typename T>
    struct seq_list_builder {
        std::vector<T> items;
        seq_list_builder(T v) { items.emplace_back(std::move(v)); }
        seq_list_builder& operator()(T v) { items.emplace_back(std::move(v)); return *this; }
        template <typename SeqT>
        operator SeqT() const { return SeqT(items.begin(), items.end()); }
    };
    template <typename K, typename V>
    inline map_list_builder<K, V> list_of(K k, V v) { return map_list_builder<K, V>(std::move(k), std::move(v)); }
    template <typename T>
    inline seq_list_builder<T> list_of(T v) { return seq_list_builder<T>(std::move(v)); }
}
