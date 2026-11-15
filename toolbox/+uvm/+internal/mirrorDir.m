function folder = mirrorDir(url)
%MIRRORDIR  Cache folder of the bare git mirror for URL (it may not exist yet).

    folder = fullfile(uvm.internal.home(), 'git', regexprep(url, '[^A-Za-z0-9._-]', '_'));
end
