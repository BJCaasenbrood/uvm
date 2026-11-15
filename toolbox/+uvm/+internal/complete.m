function choices = complete(kind)
%COMPLETE  Suggestions for tab completion (see toolbox/functionSignatures.json).
%   KIND is 'locked' (packages in the uvm.lock of the project in the
%   current folder), 'available' (names in the locally cached registries),
%   'registries' (configured registry names) or 'docs' (documentation pages).
%   Only reads local files and never errors, so completion stays fast.

    choices = {};
    try
        switch kind
            case 'locked'
                root = uvm.internal.findRoot(pwd);
                if ~isempty(root)
                    lock = uvm.internal.readLock(fullfile(root, 'uvm.lock'));
                    if ~isempty(lock)
                        choices = {lock.packages.name};
                    end
                end
            case 'available'
                cfg = uvm.internal.config();
                registries = cfg.registries;
                root = uvm.internal.findRoot(pwd);
                if ~isempty(root)
                    project = uvm.internal.loadProject(root);
                    registries = [project.manifest.registries; registries];
                end
                for r = registries(:)'
                    if ~isfolder(uvm.internal.mirrorDir(r.url))
                        continue   % never download while completing
                    end
                    choices = [choices, fieldnames(uvm.internal.readRegistry(r, [], false))']; %#ok<AGROW>
                end
            case 'registries'
                cfg = uvm.internal.config();
                choices = {cfg.registries.name};
            case 'docs'
                listing = dir(fullfile(fileparts(fileparts(fileparts(mfilename('fullpath')))), 'doc', '*.html'));
                choices = regexprep({listing.name}, '\.html$', '');
        end
    catch
        choices = {};
    end
    choices = unique(choices);
end
