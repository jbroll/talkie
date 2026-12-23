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

    # A kit also has the models it ships with
    proc roots {} {
        variable install
        list [root] {*}[expr {[info exists ::kit_id] ? [list [file join $install models]] : {}}]
    }

    proc path {model_dir name} {
        foreach root [roots] {
            if {[file exists [file join $root $model_dir $name]]} { return [file join $root $model_dir $name] }
        }
        file join [root] $model_dir $name
    }

    variable hub https://huggingface.co

    # Models Talkie can download: engine, name, repository, commit, then each file's name, size and SHA-256
    variable downloads {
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
        {whisper-ov distil-small.en-int8-ov OpenVINO/distil-small.en-int8-ov 9d874d8a50e50e33840aa764e6e74829e166a25f {
            README.md 4245 10c3f332aa76da9eb71ba9c5f6470bc1496a3a6849a0f55113ca167b988d23ff
            added_tokens.json 34604 560be47bea388757f8d4cc185c5d82067426cbb6361e38016dd90ddc01ab203a
            config.json 1322 f9ccca54632e74d87b0df9abaf9b267c101d694df8cd9dd28f19e300790bcee1
            generation_config.json 1913 d519cf10f4c916bd3300cfabbce79290b1e7309b2fb08f59a34bb1ae93b15329
            merges.txt 456318 1ce1664773c50f3e0cc8842619a93edc4624525b728b188a9e0be33b7726adc5
            normalizer.json 52666 bf1c507dc8724ca9cf9903640dacfb69dae2f00edee4f21ceba106a7392f26dd
            openvino_decoder_model.bin 78416304 250247c01c7e410aaa97c88935122222cbf01fd0382a27eaacb4b05526ef7a77
            openvino_decoder_model.xml 399704 51d5c902081964ec34418def5692817893c71a4ac258a52eb7e4f61c565aabaf
            openvino_detokenizer.bin 749930 7045e2ab69c216fa4ef1d129fcce4d36bcf5583f01b823279278b52626238e0c
            openvino_detokenizer.xml 9699 23710d0cd2f2b180779d6268b0e626d9a5fd22f65b781ac20a4e3eead41b2220
            openvino_encoder_model.bin 92204644 b1f088ece904cfd09ad2c5128274e3ba10122a58e1bb3d8b684d33fb47e46aaf
            openvino_encoder_model.xml 554237 a32811febac5463cb5d4323ba256ae21a4586a2d09f931c55cbde8d4632023b7
            openvino_tokenizer.bin 2022483 a102be5d53c1450d69ba52742fa7dcd5b90a9ff4245e176c81f7fe0db5da253c
            openvino_tokenizer.xml 27014 112d06c87a602f4e3c3798e92eb82e6b712b26dca999b8f865d49788281d0c90
            preprocessor_config.json 356 994838f1fa6462c8b9b3c90edada831f11f3dd8b4664634e18f4694d005c9dbf
            special_tokens_map.json 2169 c6cbecbafaaab9c96b863e3db6739b97cfcbba85705a67f0eeac6eb3d10e86a9
            tokenizer.json 3855494 15eafad71d367e566543a65ed777d4acb7919f0767d73ebe106fc62613b9cb8a
            tokenizer_config.json 282529 7e3b77e4d42b9958b9c2772089eaaa8336e740fe2bf15b293bfd323dff48a802
            vocab.json 999186 f6bd25a65e4e63ca31360e9fb11c7e4f9a391a78385d640acd814092dd6eee4f
        }}
        {whisper-ov whisper-small.en-int8-ov OpenVINO/whisper-small.en-int8-ov cc80452e452a46978219a7069ed96a6e47cabe44 {
            README.md 4249 80d91d030f23c8824178975dd07f0f0ca1382e8706a1bb7030859fe627f893d3
            added_tokens.json 34604 560be47bea388757f8d4cc185c5d82067426cbb6361e38016dd90ddc01ab203a
            config.json 1277 99bab42bf2040dc12c4f905fa98d8891ad783db26e7b2221a8fcc730c5fe5c90
            generation_config.json 1926 18ac89af389de6a5d999b412bcd25dbae257a896269fbd27053800a507f1ec5b
            merges.txt 456318 1ce1664773c50f3e0cc8842619a93edc4624525b728b188a9e0be33b7726adc5
            normalizer.json 52666 bf1c507dc8724ca9cf9903640dacfb69dae2f00edee4f21ceba106a7392f26dd
            openvino_config.json 451 6202273df47265ad2b84dcdbe6ff0bd7127838b8d442747e04e3206e0961bddf
            openvino_decoder_model.bin 154571184 d7746da91edc40f2762dbe8c7c47ebfd4bdd7adf54b238efe12396cf79f7c944
            openvino_decoder_model.xml 1092851 3fd6724d9d5bfe28370d1f0aa3e62ceb9db4016777daffa0aade87988a861da4
            openvino_detokenizer.bin 749930 7045e2ab69c216fa4ef1d129fcce4d36bcf5583f01b823279278b52626238e0c
            openvino_detokenizer.xml 9699 6b6e686c29b3b0475c6f3a4e8bc9e64356da058a1d00d86788790ff3ae7ed36c
            openvino_encoder_model.bin 92204656 32461654628c8a3c2a6279234cedb436844d130e4d9ce062e28b6cc2e432ec07
            openvino_encoder_model.xml 574964 778225a033690a0661cfdfd79352c569e34943754ef394234df8ffb507049430
            openvino_tokenizer.bin 1926439 8c9def49b61ff1cdd929b1c4b035e6714f69157587ada9cbb61cb15d6248ea2b
            openvino_tokenizer.xml 27011 c7528b7f29f3c425c9b3a8d75a617766d1acfe66e67472fddfdad8cb8702a55b
            preprocessor_config.json 356 994838f1fa6462c8b9b3c90edada831f11f3dd8b4664634e18f4694d005c9dbf
            special_tokens_map.json 2173 98bdf3ec5b32e31575b02f64b0a32bde7c0449075d34484a7df9bdd3cdeb9fb9
            tokenizer.json 3855707 287537d5be89a39bd18e7e3875ad9900faa668493fb759392b8f52a492eca5db
            tokenizer_config.json 282692 7498445adabf4fd836db90b0f0d979ca9dc0b543528e5d9f1912430a5879e212
            vocab.json 798156 3ba3c3109ff33976c4bd966589c11ee14fcaa1f4c9e5e154c2ed7f99d80709e7
        }}
        {whisper-ov whisper-large-v3-turbo-int8-ov OpenVINO/whisper-large-v3-turbo-int8-ov b568445dd5dc8c695bde596f8acbb4694fd6ba64 {
            README.md 6928 5d31d3988be3a54b10fb8bab7387c4338d05d6250f471b2f48159f4d006cb569
            added_tokens.json 34648 3c51f66c4c21f9e126970078f11ae77a78c74aee8df606ee9daba86e467108e0
            config.json 1192 bfd92c097547ab12cb42abae8008be5a59a91fdc5ab39acce24489eb8a3e8a86
            generation_config.json 3767 4617fcca458af3b91a103143aaac919c1ab6680b552d7abd10811b7248bd77b4
            merges.txt 493869 2df2990a395e35e8dfbc7511e08c12d56018d8d04691e0133e5d63b21e154dc6
            normalizer.json 52666 bf1c507dc8724ca9cf9903640dacfb69dae2f00edee4f21ceba106a7392f26dd
            openvino_config.json 622 9da38e88cec069ad54699d627f1c59d36c36a3dfb54b5e1bb5cfdf5832efaf03
            openvino_decoder_model.bin 172534710 c064991cbafc4381567d29972b7013dc24026de9c326d03eb1e6e4fc44aa959f
            openvino_decoder_model.xml 391642 aeb09fafbf1c0cbf84baf30f46763436005822faf3b365359b8de0aa04f03047
            openvino_detokenizer.bin 736198 f2b3c47825a1089525ff65c0c8e49271e1dee69a401a04fc827ac2de5b7766e4
            openvino_detokenizer.xml 9779 6e106a14f14b0771b46b7948a99b1d819ff93b2455b7da8f47761ab9dba9dc56
            openvino_encoder_model.bin 645332592 0590a8f35f96d57801c55990028d917821ac721026e34b7f3f59d7561fc908e6
            openvino_encoder_model.xml 1518660 60713d4ed3a8ac8ee020e11c4737ec276d14cabc6a082537bddf2c00ba6ce070
            openvino_tokenizer.bin 1898973 adfa3d9a2920d0f314121270a960ab331ec0f05838544bb8ecaaa422282a6fd4
            openvino_tokenizer.xml 27091 cba304e7bad54773b9d2cbccfbc8501117ecf2e3c0f4f5331742a0a3c9feed93
            preprocessor_config.json 357 654cf18d3e163b948ceaf9766da56ce0b52de265d58673cf61c9376f126bd499
            special_tokens_map.json 2186 baea4ea09372eb4fca86b4e4346139fd73cb807d5087e9de0948e971739c3e74
            tokenizer.json 3930645 5c1bf30c9e716e1477bedef846b01be0013daecb89e9e3ef7ab89b23c178df1b
            tokenizer_config.json 282873 3c75940dfce3a294fca7041a5faff011677f1b68fa85e47511bb8cf6dccaded6
            vocab.json 835528 6788c80b082e9b0d1393147d3a3e62ba19285ac0c82ace8e5ef00f37ead58971
        }}
        {whisper-cpp ggml-tiny.en.bin ggerganov/whisper.cpp 5359861c739e955e79d9a303bcbc70fb988958b1 {
            ggml-tiny.en.bin 77704715 921e4cf8686fdd993dcd081a5da5b6c365bfde1162e72b08d75ac75289920b1f
        }}
        {whisper-cpp ggml-base.en.bin ggerganov/whisper.cpp 5359861c739e955e79d9a303bcbc70fb988958b1 {
            ggml-base.en.bin 147964211 a03779c86df3323075f5e796cb2ce5029f00ec8869eee3fdfb897afe36c6d002
        }}
        {whisper-cpp ggml-parakeet-tdt-0.6b-v3-q4_k.bin ggml-org/parakeet-GGUF 35156454d1a39de06863303dd209fd2bed6ee079 {
            ggml-parakeet-tdt-0.6b-v3-q4_k.bin 415611879 8b205b8b39c6535e153de6fb11c51db46125d45c4f16ba496fe41a0fe71b885e
        }}
        {whisper-cpp ggml-small.en.bin ggerganov/whisper.cpp 5359861c739e955e79d9a303bcbc70fb988958b1 {
            ggml-small.en.bin 487614201 c6138d6d58ecc8322097e0f987c32f1be8bb0a18532a3f88f734d1bbf9c41e5d
        }}
        {whisper-cpp ggml-medium.en-q5_0.bin ggerganov/whisper.cpp 5359861c739e955e79d9a303bcbc70fb988958b1 {
            ggml-medium.en-q5_0.bin 539225533 76733e26ad8fe1c7a5bf7531a9d41917b2adc0f20f2e4f5531688a8c6cd88eb0
        }}
        {whisper-cpp ggml-large-v3-turbo-q5_0.bin ggerganov/whisper.cpp 5359861c739e955e79d9a303bcbc70fb988958b1 {
            ggml-large-v3-turbo-q5_0.bin 574041195 394221709cd5ad1f40c46e6031ca61bce88931e6e088c188294c6d5a55ffa7e2
        }}
        {whisper-cpp ggml-parakeet-tdt-0.6b-v3-q8_0.bin ggml-org/parakeet-GGUF 35156454d1a39de06863303dd209fd2bed6ee079 {
            ggml-parakeet-tdt-0.6b-v3-q8_0.bin 668757119 4d64e9e96c2792186d072fde0034df0ad670cf680a2f53069052ead827fd600e
        }}
        {whisper-cpp ggml-large-v3-q5_0.bin ggerganov/whisper.cpp 5359861c739e955e79d9a303bcbc70fb988958b1 {
            ggml-large-v3-q5_0.bin 1081140203 d75795ecff3f83b5faa89d1900604ad8c780abd5739fae406de19f23ecd98ad1
        }}
        {sherpa-onnx sherpa-onnx-moonshine-tiny-en-int8 csukuangfj/sherpa-onnx-moonshine-tiny-en-int8 bf2b762c076d8ea61e2af0b3851c9564fb77552e {
            LICENSE 1071 29f60769d1779eb7e196d96b8d2dd471d0263cf8200c79e55c0c00183971ee1b
            README.md 175 47c3767ed840f4176000cd6b8bab82c6c5e0acfc1c702d93cdefe85ee48d7d89
            cached_decode.int8.onnx 45264830 2aff28bba6a03d8dcf5c9feac45462629bae37317442299f28115ad09da773f6
            encode.int8.onnx 18249187 8774dfba578de027ec6595c2c654a0836434489bc963a0db124a7f181f571acb
            preprocess.onnx 6800738 f33addce61a143460fe753b5ee5b7db255e5140b5b779c065b94f6c83ff0bf4e
            tokens.txt 436688 1165c2aeb9f72f457a83be2d459a09054f27490acd9b41bd43794dfd25e296ea
            uncached_decode.int8.onnx 53216096 216737000dd5881a17aa043f6bbd286add33e4c3b0ae257153e2ec15438bdc41
        }}
        {sherpa-onnx sherpa-onnx-nemo-canary-180m-flash-en-es-de-fr-int8 csukuangfj/sherpa-onnx-nemo-canary-180m-flash-en-es-de-fr-int8 9077164e0d3dd1d5353743e89ceaa1d3a770838c {
            decoder.int8.onnx 74437848 e41a2ab9c0c2fe81a1e8ade5a45fb02a74bc4db7d1f91b89a54a25e2cf79cba2
            encoder.int8.onnx 132678643 7a75b4e2a5857a6dcc0819503bbe3fad66943db4a3ccf21d3f27c633667d303f
            tokens.txt 53555 2dae6fc7815f9640645e0c765522b278ee0cef49b482d91f6913e334628d3e77
        }}
        {sherpa-onnx sherpa-onnx-moonshine-base-en-int8 csukuangfj/sherpa-onnx-moonshine-base-en-int8 052b0798ad1bf046a140fdd4efcd9426530fa3f5 {
            LICENSE 1071 29f60769d1779eb7e196d96b8d2dd471d0263cf8200c79e55c0c00183971ee1b
            README.md 175 47c3767ed840f4176000cd6b8bab82c6c5e0acfc1c702d93cdefe85ee48d7d89
            cached_decode.int8.onnx 99983837 2db74e51cedf64a8b1be3c8192e0bb5e4923af0e90bd9e87f8e8771873f8ea03
            encode.int8.onnx 50311494 7e38770f776f2e5583a53b052936005df2ba5c833d7e09c2a5fd796b94bf73e2
            preprocess.onnx 14077290 ffa630d395c5ccf76f5d4954be5b882df76aaf6491519ec01fd82ea7a3819fb2
            tokens.txt 436688 1165c2aeb9f72f457a83be2d459a09054f27490acd9b41bd43794dfd25e296ea
            uncached_decode.int8.onnx 122120451 c01f4b35093bcac20d352d23a75a539e772964579f9d024a90e5e6f09cae9987
        }}
        {sherpa-onnx sherpa-onnx-nemo-parakeet-tdt-0.6b-v2-int8 csukuangfj/sherpa-onnx-nemo-parakeet-tdt-0.6b-v2-int8 84b478d541cdbf0c296a7ab5f1e20a6f8f998114 {
            README.md 4736 4843729c2dda1634a44fbca7be2d01dc69c4c1ccc7cbd76d9c72435a236cb513
            decoder.int8.onnx 7257753 4d097bae3bac5c96018d5293ba39f1b657296102b142affda40378f38b020f41
            encoder.int8.onnx 652282309 92a10bd9c23936ea0566c29f963bc57c2a5df4261b6a8921c39abea66557ca8b
            joiner.int8.onnx 1739080 77a29f3e5ac7d37074e0af465391b80f314015d5b97f0f90c6c7767f1d56f428
            tokens.txt 9384 ec182b70dd42113aff6c5372c75cac58c952443eb22322f57bbd7f53977d497d
        }}
        {sherpa-onnx sherpa-onnx-nemo-parakeet-tdt-0.6b-v3-int8 csukuangfj/sherpa-onnx-nemo-parakeet-tdt-0.6b-v3-int8 47ae16ffe8296c615b38407145d645adf5f9e8c0 {
            README.md 4905 701a3375e3fe77308d280c673d34146162d2f1602b44f97d99086e3f537a1119
            bpe.vocab 117408 41d5e71b3591642eff088151efd7acd4e750124cc0054c8ba9fa3245187a4804
            decoder.int8.onnx 11845274 0222a86147299d4dee90edf95b6d13827edb42ad8b7c9cf0b2582f030937c0b5
            encoder.int8.onnx 653312901 269c3819b33395c9a85b68afa6378d76cb52ccb2f38cb9e657285c23e0a1ebe8
            joiner.int8.onnx 6355277 cbd02f3696e9944970111fb439d9c3fd365a80374565f13f2b9c7007d253fc98
            tokens.txt 93939 d58544679ea4bc6ac563d1f545eb7d474bd6cfa467f0a6e2c1dc1c7d37e3c35d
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

    # The names people see. Settings and folders keep the model's own name.
    variable titles {
        whisper-tiny.en-int8-ov                                 "Whisper tiny"
        whisper-base.en-int8-ov                                 "Whisper base"
        whisper-small.en-int8-ov                                "Whisper small"
        whisper-large-v3-turbo-int8-ov                          "Whisper large turbo"
        distil-small.en-int8-ov                                 "Distil small"
        ggml-tiny.en.bin                                        "Whisper tiny"
        ggml-base.en.bin                                        "Whisper base"
        ggml-small.en.bin                                       "Whisper small"
        ggml-medium.en-q5_0.bin                                 "Whisper medium"
        ggml-large-v3-turbo-q5_0.bin                            "Whisper large turbo"
        ggml-large-v3-q5_0.bin                                  "Whisper large"
        ggml-parakeet-tdt-0.6b-v3-q4_k.bin                      "Parakeet v3 compact"
        ggml-parakeet-tdt-0.6b-v3-q8_0.bin                      "Parakeet v3"
        sherpa-onnx-nemo-parakeet-tdt-0.6b-v2-int8              "Parakeet v2"
        sherpa-onnx-nemo-parakeet-tdt-0.6b-v3-int8              "Parakeet v3"
        sherpa-onnx-nemo-parakeet_tdt_ctc_110m-en-36000-int8    "Parakeet 110M"
        sherpa-onnx-nemo-canary-180m-flash-en-es-de-fr-int8     "Canary 180M"
        sherpa-onnx-moonshine-tiny-en-int8                      "Moonshine tiny"
        sherpa-onnx-moonshine-base-en-int8                      "Moonshine base"
        sherpa-onnx-sense-voice-zh-en-ja-ko-yue-int8-2025-09-09 "SenseVoice"
        sherpa-onnx-whisper-tiny.en                             "Whisper tiny"
        sherpa-onnx-streaming-zipformer-en-2023-02-21           "Zipformer 2023-02-21"
        sherpa-onnx-streaming-zipformer-en-2023-06-21           "Zipformer 2023-06-21"
        sherpa-onnx-streaming-zipformer-en-2023-06-26           "Zipformer 2023-06-26"
    }

    proc title {name} {
        variable titles
        if {[dict exists $titles $name]} { return [dict get $titles $name] }
        regsub {^vosk-model-(en-us-)?} $name "Vosk "
    }

    proc megabytes {bytes} { format "%.0f MB" [expr {$bytes / 1e6}] }

    # Silero is small and ships with the installation, whatever the root is
    proc silero {} {
        variable install
        file join $install models vad silero_vad_16k.xml
    }
}
