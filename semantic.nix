{ pointyLib, pointy-lang }:
{ cfg, templates }:
let
  inherit (cfg) pkgs;
  system = "x86_64-linux";
  lang = pointy-lang.lib.forSystem { inherit system pkgs; };
  extensions = pointy-lang.pointyExtensions.${system};
  source =
    assert cfg ? source != cfg ? program
      || throw "pointy.nix: specify exactly one of source or program";
    cfg.source or (lang.program cfg.program.name (self:
      let
        declarations = owner:
          if owner ? declarations then owner.declarations lang self else [ ];
        declare = template:
          let inherit (template) contract;
          in declarations contract ++ [ { ${contract.name} = contract.interface lang self; } ];
      in
      declarations cfg.program ++ builtins.concatMap declare (builtins.attrValues templates)
    )).entry;
  document = lang.schema { entry = source; inherit extensions; };
  interfaces = (lang.readSchema document).interfaces;
  metas = pointyLib.templateMeta { inherit templates interfaces; embedded = cfg ? program; };
  certify = lang.certifier { entry = source; inherit extensions; };
  applicationsCheck =
    { applications, steps }:
    lang.applicationsCheck {
      entry = source;
      inherit extensions;
      applications = pkgs.lib.filterAttrs (id: _: (builtins.tryEval steps.${id}.outPath).success) applications;
    };
in
{
  inherit source metas certify applicationsCheck;
}
