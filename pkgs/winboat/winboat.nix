# WinBoat do nixpkgs com três ajustes locais no app:
# - usa um id válido para o QEMU no passthrough USB (o id "vid:pid" era
#   rejeitado pelo QEMU e o erro ficava só no console, sem chegar ao log);
# - lê o QMP em linhas JSON completas, sem quebrar quando uma resposta grande
#   chega dividida em vários chunks TCP;
# - mantém o ajuste legado da RX 5500 XT (vfio-pci) para a especialização
#   `windows-vfio`, hoje arquivada/desativada; o patch só entra em ação
#   quando o boot atual realmente usa essa especialização.
{ winboat }:
winboat.overrideAttrs (oldAttrs: {
  patches = (oldAttrs.patches or [ ]) ++ [
    ./winboat-usb-qmp.patch
    ./winboat-vfio-gpu.patch
  ];
})
