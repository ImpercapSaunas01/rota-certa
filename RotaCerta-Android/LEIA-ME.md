# Rota Certa – app Android

Aplicativo desenvolvido por **Impercap Saunas**.

App de rotas para entregadores: cola ou escaneia as etiquetas, calcula a melhor ordem
das paradas e abre cada uma no Google Maps ou no Waze.

## Gerar o APK de graça pelo GitHub (sem instalar nada no computador)

1. Crie uma conta em https://github.com (se ainda não tiver).
2. Clique em **New repository**, dê o nome `rota-certa` e crie.
3. Na página do repositório, clique em **uploading an existing file** e arraste
   **todo o conteúdo desta pasta** (inclusive a pasta `.github`). Clique em **Commit changes**.
   - Se o navegador esconder a pasta `.github`, crie o arquivo manualmente:
     **Add file → Create new file**, nome `.github/workflows/build.yml`, e cole o conteúdo do arquivo.
4. Abra a aba **Actions**. O processo "Gerar APK" roda sozinho (leva uns 3 a 5 minutos).
5. Quando ficar verde, clique nele e baixe **RotaCerta-apk** no fim da página (vem em .zip).
6. Descompacte e envie o `RotaCerta.apk` para o celular (WhatsApp, Drive, cabo).
7. No celular, abra o arquivo e permita **instalar apps de fontes desconhecidas** quando pedir.

## Ou pelo Android Studio

Abra esta pasta no Android Studio e use **Build → Build APK(s)**.

## Observações

- O leitor de QR Code usa a câmera por foto. A leitura usa o leitor nativo do Android;
  como reserva, baixa a biblioteca jsQR da internet na primeira vez.
- O APK gerado é de teste ("debug"), ótimo para uso próprio. Para publicar na Play Store
  é preciso gerar uma versão assinada.
- Para atualizar o app, troque o arquivo `app/src/main/assets/index.html` e envie de novo.
