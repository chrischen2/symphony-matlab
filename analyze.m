function out = analyze(path)
%ANALYZE Convenience shortcut for Symphony offline analysis on macOS/Linux.
%
%   analyze()         - open the offline file browser (prompts for file).
%   analyze(path)     - open the offline file browser on the given file.
%   data = analyze(path) - load the file into a MATLAB struct (no UI).
%
%   This does not touch the Symphony.Core .NET assemblies, so it works on
%   macOS and Linux without a Windows MATLAB install.

    here = fileparts(mfilename('fullpath'));
    addpath(fullfile(here, 'src', 'main', 'matlab'));

    if nargout > 0
        if nargin < 1
            [name, folder] = uigetfile({'*.h5', 'Symphony experiment (*.h5)'}, ...
                'Open Symphony experiment');
            if isequal(name, 0)
                out = [];
                return;
            end
            path = fullfile(folder, name);
        end
        out = symphonyui.analysis.loadH5(path);
        return;
    end

    if nargin < 1
        symphonyui.analysis.browseH5();
    else
        symphonyui.analysis.browseH5(path);
    end
end
