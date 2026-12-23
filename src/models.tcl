# models.tcl - where models are on disk, and which ones can be downloaded
namespace eval ::models {
    variable install [file dirname [file dirname [file normalize [info script]]]]

    proc data_home {} {
        expr {[info exists ::env(XDG_DATA_HOME)] && $::env(XDG_DATA_HOME) ne ""
            ? $::env(XDG_DATA_HOME)
            : [file join $::env(HOME) .local share]}
    }

    proc root {} {
        variable install
        if {[info exists ::env(TALKIE_MODELS)] && $::env(TALKIE_MODELS) ne ""} {
            return [file normalize $::env(TALKIE_MODELS)]
        }
        if {[info exists ::kit_id]} { return [file normalize [file join [data_home] talkie models]] }
        return [file join $install models]
    }

    proc path {model_dir name} { file join [root] $model_dir $name }

    variable hub https://huggingface.co

    # Models Talkie can download: engine, name, repository, commit, then each file's name, size and SHA-256
    variable downloads {
        {whisper-ov whisper-base.en-int8-ov OpenVINO/whisper-base.en-int8-ov 3b292a83752fbfcad0bd6384bcf71d0b1fc4fe74 {
            README.md 4239 a31c09f57a2c02f70cd3653ae5d1b20bfbbb2735dc530756613b443ac7b23555
            added_tokens.json 34604 560be47bea388757f8d4cc185c5d82067426cbb6361e38016dd90ddc01ab203a
            config.json 1272 ae9ba0d02f244aa48df4d8637fcf3ce517229fb9148ecef13d44ac83b7e2a6c3
            generation_config.json 1526 7eb6f9dca9df06ca5ae8ed43ee5b05b200af22fedbb3fe7e0f10ea354e44b641
            merges.txt 456318 1ce1664773c50f3e0cc8842619a93edc4624525b728b188a9e0be33b7726adc5
            normalizer.json 52666 bf1c507dc8724ca9cf9903640dacfb69dae2f00edee4f21ceba106a7392f26dd
            openvino_config.json 449 0df030689716fda7e84b202a90c49e5a8123d43b3b74a444c913c2b8ada484d5
            openvino_decoder_model.bin 52439472 fa97c0aa3989311aca9eeaa72997d2d14ae112b0c8a54d055a4d7dca88bca1e9
            openvino_decoder_model.xml 564428 427586ba26761013ac9cbedbec132b574ff0d522542e2c0b6e5b885b8c7dce34
            openvino_detokenizer.bin 749930 7045e2ab69c216fa4ef1d129fcce4d36bcf5583f01b823279278b52626238e0c
            openvino_detokenizer.xml 9699 15699b574239b9d4e6ce9e37a97db2b179d3907f4afb8ee7f7950b61bb9f6902
            openvino_encoder_model.bin 23097456 f2efb087f58680a7d7cc9916a3ab8712e776ddf579b7dcce38945da08441609b
            openvino_encoder_model.xml 295834 79dc09241718475ca14277bb16766cfb688b279f412cae8972b1c1857863ae3a
            openvino_tokenizer.bin 1926439 8c9def49b61ff1cdd929b1c4b035e6714f69157587ada9cbb61cb15d6248ea2b
            openvino_tokenizer.xml 27011 e23e9eb65cd4e0cfd7425a6a329dda7a961453fcdcec6ba4d8e8d0614b239e9a
            preprocessor_config.json 356 994838f1fa6462c8b9b3c90edada831f11f3dd8b4664634e18f4694d005c9dbf
            special_tokens_map.json 2173 98bdf3ec5b32e31575b02f64b0a32bde7c0449075d34484a7df9bdd3cdeb9fb9
            tokenizer.json 3855707 287537d5be89a39bd18e7e3875ad9900faa668493fb759392b8f52a492eca5db
            tokenizer_config.json 282692 7498445adabf4fd836db90b0f0d979ca9dc0b543528e5d9f1912430a5879e212
            vocab.json 798156 3ba3c3109ff33976c4bd966589c11ee14fcaa1f4c9e5e154c2ed7f99d80709e7
        }}
        {whisper-ov whisper-tiny.en-int8-ov OpenVINO/whisper-tiny.en-int8-ov 5b32d1ceafd990018579cb0501ee0623865feb8f {
            README.md 4239 b2ce67152cd9a791f66373bbffb0a934d2c4b26b4b15207691c8d76fd922a428
            added_tokens.json 34604 560be47bea388757f8d4cc185c5d82067426cbb6361e38016dd90ddc01ab203a
            config.json 1272 8e97a29f1f8d18ccb5e681d82ef13d68f4f7f74f0880c737e5e12315bf3404d6
            generation_config.json 1616 6a93098954b90eaf273a21e63cf3e45f814ef72275faa74589b645e44c40ac9a
            merges.txt 456318 1ce1664773c50f3e0cc8842619a93edc4624525b728b188a9e0be33b7726adc5
            normalizer.json 52666 bf1c507dc8724ca9cf9903640dacfb69dae2f00edee4f21ceba106a7392f26dd
            openvino_config.json 449 275065fa9dd91cc44574367783325c05ca53cf6e39f3cddb867dc7cf9b89edf0
            openvino_decoder_model.bin 29849520 9286e1953d8471b8257e8be414731ba27de30662b3d4ddf1c90dc90d2d1716fb
            openvino_decoder_model.xml 389347 2644c5e51241374877b4be0f10f721cb1aae7838f8f4a09f75b91f7e34ecc324
            openvino_detokenizer.bin 749930 7045e2ab69c216fa4ef1d129fcce4d36bcf5583f01b823279278b52626238e0c
            openvino_detokenizer.xml 9699 df817c6e58fe9280f9d8680b8b1fcd9af5954204917b9de0cece77a369227f14
            openvino_encoder_model.bin 10040176 0563d060a80fa1b64b57ef2abbc8436313c17f5f82893c03b4fad66a0d765f3d
            openvino_encoder_model.xml 203118 9c06fbbefabf0af98206186d63a2852058b53c54d19cccb901237b055226bf06
            openvino_tokenizer.bin 1926439 8c9def49b61ff1cdd929b1c4b035e6714f69157587ada9cbb61cb15d6248ea2b
            openvino_tokenizer.xml 27011 64e0c8309a4901ef7369dc22d1271b9188c14813259f8006141d5b7267053f71
            preprocessor_config.json 356 994838f1fa6462c8b9b3c90edada831f11f3dd8b4664634e18f4694d005c9dbf
            special_tokens_map.json 2173 98bdf3ec5b32e31575b02f64b0a32bde7c0449075d34484a7df9bdd3cdeb9fb9
            tokenizer.json 3855707 287537d5be89a39bd18e7e3875ad9900faa668493fb759392b8f52a492eca5db
            tokenizer_config.json 282692 7498445adabf4fd836db90b0f0d979ca9dc0b543528e5d9f1912430a5879e212
            vocab.json 798156 3ba3c3109ff33976c4bd966589c11ee14fcaa1f4c9e5e154c2ed7f99d80709e7
        }}
        {whisper-cpp ggml-parakeet-tdt-0.6b-v3-q8_0.bin ggml-org/parakeet-GGUF 35156454d1a39de06863303dd209fd2bed6ee079 {
            ggml-parakeet-tdt-0.6b-v3-q8_0.bin 668757119 4d64e9e96c2792186d072fde0034df0ad670cf680a2f53069052ead827fd600e
        }}
        {whisper-cpp ggml-base.en.bin ggerganov/whisper.cpp 5359861c739e955e79d9a303bcbc70fb988958b1 {
            ggml-base.en.bin 147964211 a03779c86df3323075f5e796cb2ce5029f00ec8869eee3fdfb897afe36c6d002
        }}
    }

    # Each file's path is relative to the engine's models folder
    proc downloadable {engine} {
        variable hub
        variable downloads
        lmap entry $downloads {
            lassign $entry owner name repo commit table
            if {$owner ne $engine} continue
            set files [lmap {file size sha256} $table {
                dict create path [expr {$file eq $name ? $name : "$name/$file"}] \
                    url $hub/$repo/resolve/$commit/$file size $size sha256 $sha256
            }]
            dict create name $name size [::tcl::mathop::+ {*}[lmap f $files {dict get $f size}]] files $files
        }
    }

    # The entry for one model, or "" when it cannot be downloaded
    proc download {engine name} {
        lindex [lmap model [downloadable $engine] {
            if {[dict get $model name] ne $name} continue
            set model
        }] 0
    }

    proc megabytes {bytes} { format "%.0f MB" [expr {$bytes / 1e6}] }

    # Silero is small and ships with the installation, whatever the root is
    proc silero {} {
        variable install
        file join $install models vad silero_vad_16k.xml
    }
}
